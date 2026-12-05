-module(tty_ffi).
-include_lib("kernel/include/file.hrl").
-export([stdin_is_tty/0, stdout_is_tty/0, stderr_is_tty/0, get_env/1,
         query_background/2]).
%% Exported for contract testing only; not used from Gleam.
-export([env_value_to_result/1, tty_option_enabled/3, query_background_with_ops/3]).

-define(OSC_11_QUERY, <<27, "]11;?", 7>>).
-define(MAX_RESPONSE_TIMEOUT_MS, 100).
-define(MAX_RESPONSE_BYTES, 25).

stdin_is_tty()  -> tty_option_enabled(standard_io, stdin).
stdout_is_tty() -> tty_option_enabled(standard_io, stdout).
stderr_is_tty() -> tty_option_enabled(standard_io, stderr).

%% OTP 27+ reports per-stream keys on standard_io, not standard_error.
%% OTP 26 lacks those keys, but exports prim_tty:isatty/1 for the three OS
%% streams. That internal API is capability-tested, never assumed available.
%% Do not use the aggregate terminal option: streams can be redirected
%% independently. Any failed I/O query or probe returns false, including
%% exceptions during shutdown; only absent keys permit the fallback.
tty_option_enabled(Dev, Key) ->
    tty_option_enabled(Dev, Key, prim_tty).

tty_option_enabled(Dev, Key, Probe) ->
    try
        case io:getopts(Dev) of
            Opts when is_list(Opts) ->
                option_enabled(Opts, Key, fun() -> probe_is_tty(Probe, Key) end);
            _ ->
                false
        end
    catch
        _:_ ->
            false
    end.

option_enabled(Options, Key, Probe) ->
    case proplists:lookup(Key, Options) of
        {Key, Value} -> Value =:= true;
        none -> Probe() =:= true
    end.

probe_is_tty(Probe, Key) ->
    case code:ensure_loaded(Probe) of
        {module, Probe} ->
            erlang:function_exported(Probe, isatty, 1)
                andalso Probe:isatty(Key) =:= true;
        _ ->
            false
    end.

%% Internal transport: 100 ms bounds response acquisition, not setup or
%% cleanup. Never return or release the lease before cleanup is acknowledged.
query_background(Stream, TimeoutMs) ->
    query_background_with_ops(Stream, TimeoutMs, default_query_ops()).

query_background_with_ops(Stream, TimeoutMs, Ops) ->
    case {stream_fd(Stream), response_timeout(TimeoutMs)} of
        {error, _} -> {error, nil};
        {_, 0} -> {error, nil};
        {_, Timeout} ->
            Caller = self(),
            Alias = erlang:alias(),
            {Owner, Monitor} = spawn_monitor(fun() ->
                process_flag(trap_exit, true),
                CallerMonitor = erlang:monitor(process, Caller),
                put(query_caller_monitor, {Caller, CallerMonitor}),
                Result =
                    try
                        case global:trans(
                            {{?MODULE, background_query}, self()},
                            fun() -> query_owned(Stream, Timeout, Ops) end,
                            [node()], 0
                        ) of
                            aborted -> {error, nil};
                            Reply -> Reply
                        end
                    catch
                        _:_ -> {error, nil}
                    end,
                erlang:demonitor(CallerMonitor, [flush]),
                Alias ! {Alias, Result}
            end),
            try
                receive
                    {Alias, Result} ->
                        receive
                            {'DOWN', Monitor, process, Owner, normal} -> Result;
                            {'DOWN', Monitor, process, Owner, _} -> {error, nil}
                        end;
                    {'DOWN', Monitor, process, Owner, _} ->
                        {error, nil}
                end
            after
                erlang:unalias(Alias),
                erlang:demonitor(Monitor, [flush])
            end
    end.

query_owned(Stream, Timeout, Ops) ->
    case perform(getopts, [standard_io], Ops) of
        Options when is_list(Options) ->
            case option_enabled(Options, Stream, fun() ->
                perform(isatty, [Stream], Ops)
            end) of
                true -> query_with_reader(Stream, Timeout, Ops);
                false -> {error, nil}
            end;
        _ ->
            {error, nil}
    end.

query_with_reader(Stream, Timeout, Ops) ->
    case perform(get_reader, [], Ops) of
        {ok, Reader} ->
            try
                case perform(pause_input, [Reader], Ops) of
                    ok -> query_with_terminal(Stream, Timeout, Ops);
                    _ -> {error, nil}
                end
            after
                ensure_ok(resume_input, [Reader], Ops)
            end;
        _ ->
            {error, nil}
    end.

query_with_terminal(Stream, Timeout, Ops) ->
    case perform(get_terminal_mode, [Stream], Ops) of
        {ok, Terminal} ->
            try
                case perform(set_terminal_raw, [Terminal], Ops) of
                    ok -> query_with_input(Terminal, Timeout, Ops);
                    _ -> {error, nil}
                end
            after
                ensure_ok(restore_terminal_mode, [Terminal], Ops)
            end;
        _ ->
            {error, nil}
    end.

query_with_input(Terminal, Timeout, Ops) ->
    case perform(open_input, [Terminal], Ops) of
        {ok, Input} ->
            try
                %% The write itself is synchronous. Its completion starts the
                %% one response deadline; polling never extends that deadline.
                case perform(write, [Input, ?OSC_11_QUERY], Ops) of
                    ok -> read_response(Input, now_ms() + Timeout, Ops, <<>>, false);
                    _ -> {error, nil}
                end
            after
                ensure_ok(close_input, [Input], Ops)
            end;
        _ ->
            {error, nil}
    end.

read_response(_Input, _Deadline, _Ops, Acc, _Esc)
        when byte_size(Acc) >= ?MAX_RESPONSE_BYTES ->
    {error, nil};
read_response(Input, Deadline, Ops, Acc, Esc) ->
    case remaining_ms(Deadline) of
        0 ->
            {error, nil};
        Remaining ->
            case perform(read, [Input, Remaining], Ops) of
                {ok, <<Byte>>} ->
                    case remaining_ms(Deadline) of
                        0 -> {error, nil};
                        _ ->
                            Response = <<Acc/binary, Byte>>,
                            case Byte =:= 7 orelse (Esc andalso Byte =:= $\\) of
                                true -> {ok, Response};
                                false ->
                                    read_response(Input, Deadline, Ops, Response, Byte =:= 27)
                            end
                    end;
                no_data ->
                    receive after min(1, remaining_ms(Deadline)) -> ok end,
                    read_response(Input, Deadline, Ops, Acc, Esc);
                _ ->
                    {error, nil}
            end
    end.

perform(Key, Args, Ops) ->
    {Caller, Monitor} = get(query_caller_monitor),
    case erlang:is_process_alive(Caller) of
        false -> error(query_abandoned);
        true ->
            receive
                {'DOWN', Monitor, process, Caller, _} -> error(query_abandoned)
            after 0 ->
                erlang:apply(maps:get(Key, Ops), Args)
            end
    end.

ensure_ok(Key, Args, Ops) ->
    %% Cleanup deliberately bypasses caller cancellation and response timing.
    case erlang:apply(maps:get(Key, Ops), Args) of
        ok -> ok;
        _ -> error({cleanup_failed, Key})
    end.

response_timeout(Timeout) when is_integer(Timeout), Timeout > 0 ->
    min(Timeout, ?MAX_RESPONSE_TIMEOUT_MS);
response_timeout(_) -> 0.

stream_fd(stdin) -> "0";
stream_fd(stdout) -> "1";
stream_fd(stderr) -> "2";
stream_fd(_) -> error.

remaining_ms(Deadline) -> max(0, Deadline - now_ms()).
now_ms() -> erlang:monotonic_time(millisecond).

default_query_ops() ->
    #{
        getopts => fun io:getopts/1,
        isatty => fun(Key) -> probe_is_tty(prim_tty, Key) end,
        get_reader => fun tty_reader/0,
        pause_input => fun(Reader) -> call_tty_reader(Reader, disable) end,
        resume_input => fun(Reader) -> call_tty_reader(Reader, enable) end,
        get_terminal_mode => fun get_terminal_mode/1,
        set_terminal_raw => fun set_terminal_raw/1,
        restore_terminal_mode => fun restore_terminal_mode/1,
        open_input => fun(#{device := Device}) ->
            file:open(Device, [read, write, raw, binary])
        end,
        close_input => fun file:close/1,
        write => fun file:write/2,
        read => fun(Input, _Remaining) ->
            case file:read(Input, 1) of
                eof -> no_data;
                Result -> Result
            end
        end
    }.

%% The registered reader protocol is capability-gated to the OTP versions
%% whose prim_tty reader implements it. Never suspend or kill the reader.
tty_reader() ->
    case {os:type(), erlang:system_info(otp_release), whereis(user_drv)} of
        {{unix, _}, Version, Driver} when is_pid(Driver),
                (Version =:= "26" orelse Version =:= "27" orelse Version =:= "28") ->
            case whereis(user_drv_reader) of
                Reader when is_pid(Reader) ->
                    case erlang:process_info(Reader, current_function) of
                        {current_function, {prim_tty, _, _}} -> {ok, Reader};
                        _ -> {error, enotsup}
                    end;
                undefined ->
                    case init:get_argument(noshell) of
                        {ok, _} -> {ok, none};
                        _ -> {error, enotsup}
                    end
            end;
        _ ->
            {error, enotsup}
    end.

call_tty_reader(none, _Request) -> ok;
call_tty_reader(Reader, Request) ->
    Alias = erlang:monitor(process, Reader, [{alias, reply_demonitor}]),
    Reader ! {Alias, Request},
    receive
        {Alias, Reply} -> Reply;
        {'DOWN', Alias, process, Reader, _} -> {error, terminated}
    end.

get_terminal_mode(Stream) ->
    case {os:type(), os:find_executable("sh")} of
        {{unix, _}, Shell} when is_list(Shell) ->
            %% Snapshot first, without mutation. The helper is owned directly
            %% by the lease holder and must exit before the holder returns.
            Script =
                "name=$(ps -o tty= -p \"$1\" 2>/dev/null); set -- $name; name=${1-}; "
                "case \"$name\" in ''|/*|*..*|*[!A-Za-z0-9/_-]*) exit 1;; esac; "
                "device=/dev/$name; mode=$(stty -g < \"$device\") || exit 1; "
                "raw=0; restore() { if [ \"$raw\" = 1 ]; then "
                "stty \"$mode\" < \"$device\" >/dev/null 2>&1; fi; }; "
                "trap restore EXIT HUP INT TERM; "
                "printf 'tty_snapshot %s\\n' \"$device\"; "
                "IFS= read -r command; "
                "if [ \"$command\" = raw ]; then "
                "raw=1; "
                "stty raw -echo min 0 time 0 < \"$device\" || exit 1; "
                "printf 'tty_raw\\n'; IFS= read -r command; fi; "
                "trap - EXIT HUP INT TERM; restore || exit 1; "
                "printf 'tty_restored\\n'",
            Port = open_port({spawn_executable, Shell}, [
                binary, {line, 512}, exit_status, use_stdio, stderr_to_stdout,
                {args, ["-c", Script, "--", os:getpid()]}
            ]),
            Context = #{port => Port},
            Snapshot = try
                case wait_port_line(Port, snapshot) of
                    {ok, Device} ->
                        case same_terminal(Device, Stream) of
                            true -> {ok, Context#{device => Device}};
                            false -> {error, enotsup}
                        end;
                    _ -> {error, enotsup}
                end
            catch
                _:_ -> {error, enotsup}
            end,
            case Snapshot of
                {ok, Terminal} -> {ok, Terminal};
                _ ->
                    _ = restore_terminal_mode(Context),
                    {error, enotsup}
            end;
        _ ->
            {error, enotsup}
    end.

same_terminal(Device, Stream) ->
    Identity = terminal_identity(Device),
    Identity =/= error andalso
        Identity =:= terminal_identity("/dev/fd/0") andalso
        Identity =:= terminal_identity("/dev/fd/" ++ stream_fd(Stream)).

terminal_identity(Device) ->
    case file:read_file_info(Device) of
        {ok, #file_info{type = device, major_device = Major,
                       minor_device = Minor, inode = Inode}} ->
            {Major, Minor, Inode};
        _ -> error
    end.

set_terminal_raw(#{port := Port}) ->
    case send_helper(Port, <<"raw\n">>) of
        ok ->
            case wait_port_line(Port, raw) of
                ok -> ok;
                _ -> {error, raw_mode_failed}
            end;
        Error -> Error
    end.

restore_terminal_mode(#{port := Port}) ->
    case erlang:port_info(Port) of
        undefined ->
            _ = wait_port_exit(Port),
            {error, helper_stopped};
        _ ->
            Restored = case send_helper(Port, <<"restore\n">>) of
                ok -> wait_port_line(Port, restored);
                Error -> Error
            end,
            Exited = wait_port_exit(Port),
            case {Restored, Exited} of
                {ok, ok} -> ok;
                _ -> {error, terminal_restore_failed}
            end
    end.

send_helper(Port, Command) ->
    try erlang:port_command(Port, Command) of
        true -> ok
    catch
        error:badarg -> {error, helper_stopped}
    end.

wait_port_line(Port, Expected) ->
    receive
        {Port, {data, {eol, <<"tty_snapshot ", Device/binary>>}}}
                when Expected =:= snapshot ->
            {ok, binary_to_list(Device)};
        {Port, {data, {eol, <<"tty_raw">>}}} when Expected =:= raw ->
            ok;
        {Port, {data, {eol, <<"tty_restored">>}}} when Expected =:= restored ->
            ok;
        {Port, {data, _}} ->
            wait_port_line(Port, Expected);
        {Port, {exit_status, Status}} ->
            put({query_port_exit, Port}, Status),
            {error, helper_stopped};
        {'EXIT', Port, _} ->
            {error, helper_stopped}
    end.

wait_port_exit(Port) ->
    case erase({query_port_exit, Port}) of
        undefined ->
            receive
                {Port, {exit_status, Status}} -> exit_result(Status);
                {Port, {data, _}} -> wait_port_exit(Port);
                {'EXIT', Port, _} -> wait_port_exit(Port)
            end;
        Status ->
            exit_result(Status)
    end.

exit_result(0) -> ok;
exit_result(_) -> {error, helper_failed}.

%% Returns {ok, Value} | {error, nil} to match Gleam's Result(String, Nil).
get_env(Name) when is_binary(Name) ->
    case unicode:characters_to_list(Name) of
        EnvName when is_list(EnvName) ->
            EnvValue = try os:getenv(EnvName)
                       catch error:badarg -> false
                       end,
            case EnvValue of
                false -> {error, nil};
                Value -> env_value_to_result(Value)
            end;
        {error, _, _} ->
            {error, nil};
        {incomplete, _, _} ->
            {error, nil}
    end.

env_value_to_result(Value) ->
    case unicode:characters_to_binary(Value) of
        EnvValue when is_binary(EnvValue) -> {ok, EnvValue};
        {error, _, _} -> {error, nil};
        {incomplete, _, _} -> {error, nil}
    end.
