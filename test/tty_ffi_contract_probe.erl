-module(tty_ffi_contract_probe).
-export([
    invalid_env_name_returns_error/0,
    invalid_env_value_returns_error/0,
    osc_non_tty_has_no_side_effects/0,
    osc_stream_fallback/0,
    osc_success_restores_and_stops_at_terminator/0,
    osc_timeout_is_bounded_and_restores/0,
    osc_failures_and_exception_restore/0,
    osc_whole_call_timeout_is_bounded/0,
    osc_blocked_cleanup_restores_before_return/0,
    osc_real_tty_handles_bare_reply/0,
    pty_bare_reply_preserves_mode/1
]).

-define(OSC_11_QUERY, <<27, "]11;?", 7>>).
-define(OSC_11_RESPONSE, <<27, "]11;rgb:ffff/0000/0000", 7>>).
-export([incomplete_env_name_returns_error/0, incomplete_env_value_returns_error/0,
         forbidden_env_names_return_error/0]).
-export([tty_options_and_fallback/0, tty_failures_return_false/0, isatty/1,
         pty_check/0]).

invalid_env_name_returns_error() ->
    tty_ffi:get_env(<<255>>) =:= {error, nil}.

%% A lone surrogate codepoint is a valid integer but not encodable as UTF-8, so
%% unicode:characters_to_binary/1 returns {error, _, _}. The OS refuses to store
%% such a value via os:putenv, so this branch can only be exercised by calling
%% the helper directly.
invalid_env_value_returns_error() ->
    tty_ffi:env_value_to_result([16#D800]) =:= {error, nil}.

osc_non_tty_has_no_side_effects() ->
    lists:all(fun(Stream) ->
        reset_probe(),
        Options = lists:keystore(Stream, 1, terminal_options(), {Stream, false}),
        Ops = fake_ops(Options, []),
        Result = tty_ffi:query_background_with_ops(Stream, 100, Ops),
        Result =:= {error, nil} andalso events() =:= [{getopts, standard_io}]
    end, [stdin, stdout, stderr]).

osc_stream_fallback() ->
    lists:all(fun({Options, ProbeResult, ShouldProbe, ExpectedResult}) ->
        reset_probe(),
        Ops = fake_ops(Options, ?OSC_11_RESPONSE),
        set_probe(isatty_result, ProbeResult),
        Result = tty_ffi:query_background_with_ops(stdout, 100, Ops),
        Result =:= ExpectedResult andalso
            lists:member({isatty, stdout}, events()) =:= ShouldProbe
    end, [
        {[{terminal, true}], true, true, {ok, ?OSC_11_RESPONSE}},
        {[{terminal, true}], false, true, {error, nil}},
        {[{terminal, true}], ebadf, true, {error, nil}},
        {[{terminal, true}], raise, true, {error, nil}},
        {[{stdout, false}], true, false, {error, nil}},
        {[{stdout, invalid}], true, false, {error, nil}},
        {[{stdout, true}], false, false, {ok, ?OSC_11_RESPONSE}}
    ]).

osc_success_restores_and_stops_at_terminator() ->
    BelResponse = <<27, "]11;rgb:ff/00/00", 7>>,
    reset_probe(),
    BelResult = tty_ffi:query_background_with_ops(
        stdout,
        100,
        fake_ops(terminal_options(), <<BelResponse/binary, "unread">>)
    ),
    BelState = {events(), remaining_input()},

    StResponse = <<27, "]11;rgb:0000/ffff/0000", 27, $\\>>,
    reset_probe(),
    StResult = tty_ffi:query_background_with_ops(
        stderr,
        100,
        fake_ops(terminal_options(), <<StResponse/binary, "unread">>)
    ),
    StState = {events(), remaining_input()},

    BelResult =:= {ok, BelResponse} andalso
        restored_after_query(BelState, standard_io) andalso
        StResult =:= {ok, StResponse} andalso
        restored_after_query(StState, standard_error).

osc_timeout_is_bounded_and_restores() ->
    reset_probe(),
    Ops = fake_ops(terminal_options(), <<>>),
    set_probe(probe_read_result, {error, nil}),
    Result = tty_ffi:query_background_with_ops(
        stdout,
        1000,
        Ops
    ),
    ReadTimeouts = [Timeout || {read, Timeout} <- events()],
    Result =:= {error, nil} andalso
        ReadTimeouts =/= [] andalso
        lists:all(fun(Timeout) -> Timeout =< 100 end, ReadTimeouts) andalso
        restored(events()).

osc_failures_and_exception_restore() ->
    WriteErrorRestored = failure_restores(write_result, {error, closed}),
    ReadErrorRestored = failure_restores(probe_read_result, {error, closed}),
    ExceptionRestored = failure_restores(probe_read_result, raise),
    RawModeErrorRestored = raw_mode_failure_restores(),
    WriteErrorRestored andalso
        ReadErrorRestored andalso
        ExceptionRestored andalso
        RawModeErrorRestored.

raw_mode_failure_restores() ->
    reset_probe(),
    Ops = fake_ops(terminal_options(), <<"ignored">>),
    set_probe(set_terminal_raw_result, {error, denied}),
    Result = tty_ffi:query_background_with_ops(stdout, 100, Ops),
    Result =:= {error, nil} andalso
        events() =:=
            [
                {getopts, standard_io},
                get_terminal_mode,
                {set_terminal_raw, saved_mode},
                {restore_terminal_mode, saved_mode}
            ].

failure_restores(Key, Value) ->
    reset_probe(),
    Ops = fake_ops(terminal_options(), <<"ignored">>),
    set_probe(Key, Value),
    Result = tty_ffi:query_background_with_ops(
        stdout,
        100,
        Ops
    ),
    Result =:= {error, nil} andalso restored(events()).

osc_whole_call_timeout_is_bounded() ->
    Results = [
        blocked_op_is_bounded(Operation) || Operation <-
        [
            {getopts, fun(_Device) -> timer:sleep(250), terminal_options() end},
            {get_terminal_mode, fun(_QueryProcess) ->
                timer:sleep(250), {ok, saved_mode}
            end},
            {write, fun(_Device, _Data) -> timer:sleep(250), ok end},
            {close_input, fun(_Input, _Timeout) -> timer:sleep(250), ok end},
            {restore_terminal_mode, fun(_Mode) -> timer:sleep(250), ok end}
        ]
    ],
    lists:all(fun(Result) -> Result end, Results).

blocked_op_is_bounded({Key, BlockingFun}) ->
    reset_probe(),
    Response = <<27, "]11;rgb:ff/00/00", 7>>,
    Ops = maps:put(Key, BlockingFun, fake_ops(terminal_options(), Response)),
    StartedAt = erlang:monotonic_time(millisecond),
    Result = tty_ffi:query_background_with_ops(stdout, 100, Ops),
    Elapsed = erlang:monotonic_time(millisecond) - StartedAt,
    io:format("OSC blocked ~p: result=~p elapsed=~p ms~n", [Key, Result, Elapsed]),
    Result =:= {error, nil} andalso Elapsed =< 100.

osc_blocked_cleanup_restores_before_return() ->
    reset_probe(),
    Ops0 = fake_ops(terminal_options(), ?OSC_11_RESPONSE),
    Table = probe_table(),
    OriginalOptions = [{echo, true}, {binary, false}, {encoding, unicode}, {log, none}],
    Parent = self(),
    {Server, Monitor} = spawn_monitor(fun() ->
        blocked_restore_io_server(Table, OriginalOptions, Parent)
    end),
    Ops = maps:put(setopts, fun(_Device, Options) ->
        io:setopts(Server, Options)
    end, Ops0),
    try
        StartedAt = erlang:monotonic_time(millisecond),
        Result = tty_ffi:query_background_with_ops(stdout, 100, Ops),
        Elapsed = erlang:monotonic_time(millisecond) - StartedAt,
        OptionsAtReturn = probe_value(Table, current_options),
        Pending = probe_value(Table, restore_pending),
        io:format(
            "OSC blocked cleanup: result=~p elapsed=~p ms options_at_return=~p "
            "restore_pending=~p~n",
            [Result, Elapsed, OptionsAtReturn, Pending]
        ),
        Server ! release_restore,
        receive
            {restore_finished, Server} -> ok
        after 1000 ->
            error(restore_handshake_timeout)
        end,
        Result =:= {error, nil} andalso Elapsed =< 100 andalso
            OptionsAtReturn =:= OriginalOptions
    after
        exit(Server, kill),
        receive
            {'DOWN', Monitor, process, Server, _} -> ok
        after 1000 ->
            error(server_cleanup_timeout)
        end
    end.

%% A real I/O request remains owned by its server when the requester dies.
%% Gate restoration explicitly, rather than relying on a delayed reply.
blocked_restore_io_server(Table, OriginalOptions, Parent) ->
    receive
        {io_request, From, ReplyAs, {setopts, OriginalOptions}} ->
            true = ets:insert(Table, {restore_pending, true}),
            receive
                release_restore -> ok
            after 1000 ->
                error(restore_release_timeout)
            end,
            true = ets:insert(Table, {current_options, OriginalOptions}),
            From ! {io_reply, ReplyAs, ok},
            Parent ! {restore_finished, self()};
        {io_request, From, ReplyAs, {setopts, Options}} ->
            true = ets:insert(Table, {current_options, Options}),
            From ! {io_reply, ReplyAs, ok},
            blocked_restore_io_server(Table, OriginalOptions, Parent)
    after 1000 ->
        error(setopts_handshake_timeout)
    end.

osc_real_tty_handles_bare_reply() ->
    case {os:type(), os:find_executable("script"), os:find_executable("erl")} of
        {{unix, Platform}, Script, Erl} when is_list(Script), is_list(Erl) ->
            Ebin = filename:dirname(code:which(tty_ffi)),
            ProbeEbin = filename:dirname(code:which(?MODULE)),
            Results = [
                pty_query_succeeds(Mode, Terminator, Platform, Script, Erl, Ebin, ProbeEbin)
                || Mode <- [noshell, interactive], Terminator <- [bel, st]
            ],
            lists:all(fun(Result) -> Result end, Results);
        {{unix, _Platform}, _Script, _Erl} ->
            false;
        _ ->
            true
    end.

pty_query_succeeds(Mode, Terminator, Platform, Script, Erl, Ebin, ProbeEbin) ->
    io:format("PTY case: ~p/~p~n", [Mode, Terminator]),
    Eval = pty_eval(Terminator),
    ErlArgs =
        case Mode of
            noshell -> ["-noshell", "-pa", Ebin, ProbeEbin, "-eval", Eval];
            interactive -> ["-pa", Ebin, ProbeEbin]
        end,
    ScriptArgs = script_args(
        Platform, Erl, ["+S", "2:2", "+SDcpu", "1", "+SDio", "1" | ErlArgs]
    ),
    Port = open_port(
        {spawn_executable, Script},
        [binary, exit_status, use_stdio, stderr_to_stdout, {args, ScriptArgs}]
    ),
    try
        Started =
            case Mode of
                noshell ->
                    true;
                interactive ->
                    case receive_until(Port, <<"1>">>, 5000, <<>>) of
                        {ok, _Output} ->
                            erlang:port_command(Port, [Eval, "\n"]);
                        error ->
                            false
                    end
            end,
        Started =:= true andalso complete_pty_query(Port, Terminator)
    after
        catch erlang:port_close(Port)
    end.

complete_pty_query(Port, Terminator) ->
    case receive_until(Port, ?OSC_11_QUERY, 5000, <<>>) of
        {ok, _Output} ->
            true = erlang:port_command(Port, pty_response(Terminator)),
            case receive_until(Port, <<"PTY_RESULT=true">>, 5000, <<>>) of
                {ok, _ResultOutput} -> wait_for_exit(Port, 5000);
                error -> false
            end;
        error ->
            false
    end.

pty_eval(Terminator) ->
    "Result = tty_ffi_contract_probe:pty_bare_reply_preserves_mode(" ++
        atom_to_list(Terminator) ++ "), "
        "io:format(\"PTY_RESULT=~p~n\",[Result]), halt().".

pty_response(bel) -> ?OSC_11_RESPONSE;
pty_response(st) -> <<27, "]11;rgb:ffff/0000/0000", 27, $\\>>.

pty_bare_reply_preserves_mode(Terminator) ->
    TtyName = string:trim(
        os:cmd("ps -o tty= -p " ++ os:getpid() ++ " 2>/dev/null")
    ),
    case valid_pty_name(TtyName) of
        true ->
            Device = filename:join("/dev", TtyName),
            Before = os:cmd("stty -g < " ++ Device ++ " 2>/dev/null"),
            OptionsBefore = io:getopts(),
            StartedAt = erlang:monotonic_time(millisecond),
            Result = tty_ffi:query_background(stdout, 100),
            Elapsed = erlang:monotonic_time(millisecond) - StartedAt,
            After = os:cmd("stty -g < " ++ Device ++ " 2>/dev/null"),
            OptionsAfter = io:getopts(),
            io:format(
                "PTY observed result=~p elapsed=~p ms mode_before=~p mode_after=~p "
                "opts_before=~p opts_after=~p reader=~p~n",
                [Result, Elapsed, Before, After, OptionsBefore, OptionsAfter,
                 whereis(user_drv_reader)]
            ),
            Result =:= {ok, pty_response(Terminator)} andalso
                Elapsed =< 100 andalso
                Before =/= [] andalso
                After =:= Before andalso
                OptionsAfter =:= OptionsBefore;
        false ->
            false
    end.

valid_pty_name([]) ->
    false;
valid_pty_name(Name) ->
    Segments = string:split(Name, "/", all),
    lists:all(
        fun(Segment) ->
            Segment =/= [] andalso
                Segment =/= "." andalso
                Segment =/= ".." andalso
                lists:all(
                    fun(Char) ->
                        (Char >= $a andalso Char =< $z) orelse
                            (Char >= $A andalso Char =< $Z) orelse
                            (Char >= $0 andalso Char =< $9) orelse
                            lists:member(Char, "_-")
                    end,
                    Segment
                )
        end,
        Segments
    ).

script_args(darwin, Erl, ErlArgs) ->
    ["-q", "/dev/null", Erl | ErlArgs];
script_args(_Platform, Erl, ErlArgs) ->
    Command = string:join([shell_quote(Arg) || Arg <- [Erl | ErlArgs]], " "),
    ["-q", "-c", Command, "/dev/null"].

shell_quote(Arg) ->
    "'" ++ lists:flatten(string:replace(Arg, "'", "'\\''", all)) ++ "'".

receive_until(Port, Marker, TimeoutMs, Acc) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    receive_until_deadline(Port, Marker, Deadline, Acc).

receive_until_deadline(Port, Marker, Deadline, Acc) ->
    case binary:match(Acc, Marker) of
        {_, _} ->
            {ok, Acc};
        nomatch ->
            Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
            receive
                {Port, {data, Data}} ->
                    receive_until_deadline(Port, Marker, Deadline, <<Acc/binary, Data/binary>>);
                {Port, {exit_status, _Status}} ->
                    io:format("PTY exited before ~p: ~p~n", [Marker, Acc]),
                    error
            after Remaining ->
                io:format("PTY timed out before ~p: ~p~n", [Marker, Acc]),
                error
            end
    end.

wait_for_exit(Port, TimeoutMs) ->
    receive
        {Port, {exit_status, 0}} -> true;
        {Port, {exit_status, _Status}} -> false
    after TimeoutMs ->
        false
    end.

terminal_options() ->
    [
        {echo, true},
        {binary, false},
        {encoding, unicode},
        {log, none},
        {terminal, true},
        {stdin, true},
        {stdout, true},
        {stderr, true}
    ].

fake_ops(Options, Input) ->
    Table = ets:new(?MODULE, [ordered_set, public]),
    true = ets:insert(Table, [{sequence, 0}, {probe_input, Input}]),
    put(probe_table, Table),
    #{
        getopts => fun(Device) ->
            record(Table, {getopts, Device}),
            Options
        end,
        isatty => fun(Key) ->
            record(Table, {isatty, Key}),
            case probe_value(Table, isatty_result) of
                raise -> error(injected_probe_failure);
                Value -> Value =:= true
            end
        end,
        setopts => fun(Device, NewOptions) ->
            record(Table, {setopts, Device, NewOptions}),
            ok
        end,
        get_terminal_mode => fun(_QueryProcess) ->
            record(Table, get_terminal_mode),
            {ok, saved_mode}
        end,
        set_terminal_raw => fun(Mode) ->
            record(Table, {set_terminal_raw, Mode}),
            case probe_value(Table, set_terminal_raw_result) of
                undefined -> ok;
                RawResult -> RawResult
            end
        end,
        restore_terminal_mode => fun(Mode) ->
            record(Table, {restore_terminal_mode, Mode}),
            ok
        end,
        pause_input => fun(Timeout) ->
            record(Table, {pause_input, Timeout}),
            {ok, fake_reader}
        end,
        resume_input => fun(Reader, Timeout) ->
            record(Table, {resume_input, Reader, Timeout}),
            ok
        end,
        open_input => fun() ->
            record(Table, open_input),
            {ok, fake_input}
        end,
        close_input => fun(InputHandle, _Timeout) ->
            record(Table, {close_input, InputHandle}),
            ok
        end,
        write => fun(Device, Data) ->
            record(Table, {write, Device, Data}),
            case probe_value(Table, write_result) of
                undefined -> ok;
                WriteResult -> WriteResult
            end
        end,
        read => fun(_InputHandle, Timeout) ->
            record(Table, {read, Timeout}),
            fake_read(Table)
        end
    }.

fake_read(Table) ->
    case probe_value(Table, probe_read_result) of
        raise ->
            error(injected_read_failure);
        undefined ->
            case probe_value(Table, probe_input) of
                <<Byte, Rest/binary>> ->
                    true = ets:insert(Table, {probe_input, Rest}),
                    {ok, <<Byte>>};
                <<>> ->
                    {error, nil}
            end;
        ReadResult ->
            ReadResult
    end.

restored_after_query({Events, Remaining}, OutputDevice) ->
    Remaining =:= <<"unread">> andalso
        lists:member({write, OutputDevice, <<27, "]11;?", 7>>}, Events) andalso
        restored(Events).

restored(Events) ->
    RawOptions = [binary, {encoding, latin1}, {echo, false}],
    OriginalOptions = [
        {echo, true},
        {binary, false},
        {encoding, unicode},
        {log, none}
    ],
    lists:member({setopts, standard_io, RawOptions}, Events) andalso
        lists:member(get_terminal_mode, Events) andalso
        lists:member({set_terminal_raw, saved_mode}, Events) andalso
        lists:any(
            fun
                ({resume_input, fake_reader, _}) -> true;
                (_) -> false
            end,
            Events
        ) andalso
        lists:member({setopts, standard_io, OriginalOptions}, Events) andalso
        lists:last(Events) =:= {restore_terminal_mode, saved_mode}.

remaining_input() ->
    probe_value(probe_table(), probe_input).

reset_probe() ->
    case erase(probe_table) of
        undefined -> ok;
        Table -> ets:delete(Table)
    end,
    ok.

set_probe(Key, Value) ->
    true = ets:insert(probe_table(), {Key, Value}),
    ok.

record(Table, Event) ->
    Sequence = ets:update_counter(Table, sequence, 1),
    true = ets:insert(Table, {{event, Sequence}, Event}),
    ok.

events() ->
    [Event || {{event, _Sequence}, Event} <- ets:tab2list(probe_table())].

probe_table() ->
    get(probe_table).

probe_value(Table, Key) ->
    case ets:lookup(Table, Key) of
        [{Key, Value}] -> Value;
        [] -> undefined
    end.

incomplete_env_name_returns_error() ->
    tty_ffi:get_env(<<195>>) =:= {error, nil}.

incomplete_env_value_returns_error() ->
    tty_ffi:env_value_to_result(<<195>>) =:= {error, nil}.

forbidden_env_names_return_error() ->
    lists:all(fun(Name) -> tty_ffi:get_env(Name) =:= {error, nil} end,
              [<<"=">>, <<"TTY=INVALID">>, <<0>>, <<"TTY", 0, "INVALID">>]).

tty_options_and_fallback() ->
    with_io([{stdin, false}, {stdout, true}, {stderr, invalid}], fun(Dev) ->
        false = tty_ffi:tty_option_enabled(Dev, stdin, ?MODULE),
        true = tty_ffi:tty_option_enabled(Dev, stdout, ?MODULE),
        false = tty_ffi:tty_option_enabled(Dev, stderr, ?MODULE)
    end),
    with_io([{terminal, true}], fun(Dev) ->
        true = tty_ffi:tty_option_enabled(Dev, stdin, ?MODULE),
        false = tty_ffi:tty_option_enabled(Dev, stdout, ?MODULE),
        false = tty_ffi:tty_option_enabled(Dev, stderr, ?MODULE)
    end),
    true.

tty_failures_return_false() ->
    lists:foreach(fun(Opts) ->
        with_io(Opts, fun(Dev) ->
            false = tty_ffi:tty_option_enabled(Dev, stdin, ?MODULE)
        end)
    end, [{error, enotsup}, {error, terminated}, invalid]),
    with_io([], fun(Dev) ->
        lists:foreach(fun(Key) ->
            false = tty_ffi:tty_option_enabled(Dev, Key, ?MODULE)
        end, [stderr, raises, throws, exits]),
        false = tty_ffi:tty_option_enabled(Dev, stdin, tty_missing_primitive),
        false = tty_ffi:tty_option_enabled(Dev, stdin, lists)
    end),
    {Pid, Ref} = spawn_monitor(fun() -> ok end),
    receive {'DOWN', Ref, process, Pid, normal} -> ok after 1000 -> error(timeout) end,
    false = tty_ffi:tty_option_enabled(Pid, stdin, ?MODULE),
    false = tty_ffi:tty_option_enabled(tty_missing_io_device, stdin, ?MODULE),
    true.

isatty(stdin) -> true;
isatty(stdout) -> false;
isatty(stderr) -> ebadf;
isatty(raises) -> error(probe_failed);
isatty(throws) -> throw(probe_failed);
isatty(exits) -> exit(probe_failed).

with_io(Opts, Check) ->
    {Pid, Ref} = spawn_monitor(fun() -> io_server(Opts) end),
    try Check(Pid)
    after
        exit(Pid, kill),
        receive {'DOWN', Ref, process, Pid, _} -> ok after 1000 -> error(timeout) end
    end.

io_server(Opts) ->
    receive
        {io_request, From, ReplyAs, getopts} ->
            From ! {io_reply, ReplyAs, Opts},
            io_server(Opts)
    end.

%% The Python PTY driver keeps every descriptor open until this handshake
%% completes. Results use files so redirecting stdout/stderr cannot hide them.
pty_check() ->
    Dir = os:getenv("TTY_TEST_DIR"),
    ok = file:write_file(filename:join(Dir, "ready"), <<>>),
    await_go(filename:join(Dir, "go"), 500),
    Native = [tty_ffi:stdin_is_tty(), tty_ffi:stdout_is_tty(), tty_ffi:stderr_is_tty()],
    Fallback = with_io([{terminal, true}], fun(Dev) ->
        [tty_ffi:tty_option_enabled(Dev, Key, prim_tty)
         || Key <- [stdin, stdout, stderr]]
    end),
    Opts = io:getopts(),
    Legacy = [proplists:get_value(Key, Opts, false) =:= true
              || Key <- [stdin, stdout, stderr]],
    Report = io_lib:format("~s~n~p ~p ~p~n~p ~p ~p~n~p ~p ~p~n~p~n",
        [erlang:system_info(otp_release)] ++ Native ++ Fallback ++ Legacy ++ [Opts]),
    ok = file:write_file(filename:join(Dir, "result"), Report).

await_go(_, 0) ->
    error(handshake_timeout);
await_go(Path, Attempts) ->
    case file:read_file(Path) of
        {ok, _} -> ok;
        {error, enoent} ->
            timer:sleep(10),
            await_go(Path, Attempts - 1)
    end.
