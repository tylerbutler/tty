-module(tty_ffi_contract_probe).
-export([invalid_env_name_returns_error/0, invalid_env_value_returns_error/0]).
-export([incomplete_env_name_returns_error/0, incomplete_env_value_returns_error/0,
         forbidden_env_names_return_error/0]).
-export([tty_options_and_fallback/0, tty_failures_return_false/0, isatty/1,
         pty_check/0]).
-export([osc_non_tty_has_no_side_effects/0, osc_stream_fallback/0,
         osc_success_restores_and_stops_at_terminator/0,
         osc_timeout_is_bounded_and_restores/0, osc_failures_and_exception_restore/0,
         osc_response_deadline_and_operation_ordering/0,
         osc_blocked_cleanup_restores_before_return/0,
         osc_caller_exit_keeps_cleanup_owned/0,
         osc_real_tty_handles_bare_reply/0, pty_bare_reply_preserves_mode/2]).

-define(OSC_11_QUERY, <<27, "]11;?", 7>>).
-define(OSC_11_RESPONSE, <<27, "]11;rgb:ffff/0000/0000", 7>>).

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
        Result = tty_ffi:query_background_with_ops(Stream, 100, fake_ops(Options, <<>>)),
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
    Results = [begin
        reset_probe(),
        Ops = fake_ops(terminal_options(), <<Response/binary, "unread">>),
        Result = tty_ffi:query_background_with_ops(Stream, 100, Ops),
        Result =:= {ok, Response} andalso remaining_input() =:= <<"unread">> andalso
            lists:member({write, {fake_input, Stream}, ?OSC_11_QUERY}, events()) andalso
            restored()
    end || {Stream, Response} <- [
        {stdout, <<27, "]11;rgb:ff/00/00", 7>>},
        {stderr, <<27, "]11;rgb:0000/ffff/0000", 27, $\\>>},
        {stdin, <<"malformed", 7>>}
    ]],
    reset_probe(),
    LongInput = <<(binary:copy(<<"x">>, 25))/binary, "unread">>,
    LongOps = fake_ops(terminal_options(), LongInput),
    Bounded = tty_ffi:query_background_with_ops(stdout, 100, LongOps) =:= {error, nil}
        andalso remaining_input() =:= <<"unread">> andalso restored(),
    Bounded andalso lists:all(fun(Result) -> Result end, Results).

osc_timeout_is_bounded_and_restores() ->
    reset_probe(),
    Ops = fake_ops(terminal_options(), <<>>),
    Before = element(2, erlang:process_info(self(), messages)),
    Started = erlang:monotonic_time(millisecond),
    Result = tty_ffi:query_background_with_ops(stdout, 1000, Ops),
    Elapsed = erlang:monotonic_time(millisecond) - Started,
    Timeouts = [Timeout || {read, Timeout} <- events()],
    After = element(2, erlang:process_info(self(), messages)),
    Result =:= {error, nil} andalso Elapsed >= 100 andalso Timeouts =/= [] andalso
        hd(Timeouts) =< 100 andalso Timeouts =:= lists:reverse(lists:sort(Timeouts)) andalso
        Before =:= After andalso restored().

osc_failures_and_exception_restore() ->
    Results = [begin
        reset_probe(),
        Ops = fake_ops(terminal_options(), ?OSC_11_RESPONSE),
        set_probe(Key, Failure),
        tty_ffi:query_background_with_ops(stdout, 100, Ops) =:= {error, nil} andalso
            restored()
    end || Key <- [pause_input, set_terminal_raw, write, read, close_input,
                   restore_terminal_mode, resume_input],
           Failure <- [{error, denied}, raise, throws, exits]],
    lists:all(fun(Result) -> Result end, Results).

osc_response_deadline_and_operation_ordering() ->
    Results = [gated_operation(Key) || Key <- [
        getopts, get_reader, pause_input, get_terminal_mode, set_terminal_raw,
        open_input, write, read, close_input, restore_terminal_mode, resume_input
    ]],
    lists:all(fun(Result) -> Result end, Results).

gated_operation(Key) ->
    reset_probe(),
    Ops0 = fake_ops(terminal_options(), ?OSC_11_RESPONSE),
    Table = probe_table(),
    Parent = self(),
    Gate = make_ref(),
    Base = maps:get(Key, Ops0),
    Block = fun(Args) ->
        Parent ! {Gate, self()},
        receive {Gate, release} -> erlang:apply(Base, Args)
        after 2000 -> error(gate_timeout)
        end
    end,
    Gated = case erlang:fun_info(Base, arity) of
        {arity, 0} -> fun() -> Block([]) end;
        {arity, 1} -> fun(A) -> Block([A]) end;
        {arity, 2} -> fun(A, B) -> Block([A, B]) end
    end,
    Ops = maps:put(Key, Gated, Ops0),
    Reply = make_ref(),
    {Caller, CallerMonitor} = spawn_monitor(fun() ->
        Parent ! {Reply, tty_ffi:query_background_with_ops(stdout, 100, Ops)}
    end),
    Owner = receive {Gate, Pid} -> Pid after 1000 -> error(gate_not_reached) end,
    OwnerMonitor = erlang:monitor(process, Owner),
    try
        %% Deliberately withhold an operation past the RESPONSE budget. This
        %% is a no-early-return assertion, not a whole-call timeout tolerance.
        Early = receive {Reply, _} -> true after 125 -> false end,
        Exclusive = competing_query_is_rejected(Ops0, Table),
        Owner ! {Gate, release},
        Result = receive {Reply, Value} -> Value after 2000 -> error(query_timeout) end,
        await_down(Caller, CallerMonitor),
        await_down(Owner, OwnerMonitor),
        Expected = case Key of read -> {error, nil}; _ -> {ok, ?OSC_11_RESPONSE} end,
        not Early andalso Exclusive andalso Result =:= Expected andalso restored()
    after
        Owner ! {Gate, release},
        finish_caller(Caller, CallerMonitor),
        erlang:demonitor(OwnerMonitor, [flush])
    end.

competing_query_is_rejected(Ops, Table) ->
    Competing = maps:put(getopts, fun(_) ->
        record(Table, unexpected_competing_operation),
        terminal_options()
    end, Ops),
    tty_ffi:query_background_with_ops(stdout, 100, Competing) =:= {error, nil} andalso
        not lists:member(unexpected_competing_operation, events()).

osc_blocked_cleanup_restores_before_return() ->
    reset_probe(),
    Ops0 = fake_ops(terminal_options(), ?OSC_11_RESPONSE),
    Table = probe_table(),
    Original = [{echo, true}, {binary, false}, {encoding, unicode}],
    Parent = self(),
    Gate = make_ref(),
    {Server, ServerMonitor} = spawn_monitor(fun() ->
        blocked_restore_io_server(Table, Original, Parent, Gate)
    end),
    Ops = Ops0#{
        set_terminal_raw => fun(Mode) ->
            Parent ! {Gate, owner, self()},
            ok = io:setopts(Server, [binary, {encoding, latin1}, {echo, false}]),
            erlang:apply(maps:get(set_terminal_raw, Ops0), [Mode])
        end,
        restore_terminal_mode => fun(Mode) ->
            ok = io:setopts(Server, Original),
            erlang:apply(maps:get(restore_terminal_mode, Ops0), [Mode])
        end
    },
    Reply = make_ref(),
    {Caller, CallerMonitor} = spawn_monitor(fun() ->
        Parent ! {Reply, tty_ffi:query_background_with_ops(stdout, 100, Ops)}
    end),
    Owner = receive {Gate, owner, Pid} -> Pid after 1000 -> error(owner_timeout) end,
    try
        receive {Gate, restore_pending} -> ok after 1000 -> error(restore_timeout) end,
        Early = receive {Reply, _} -> true after 125 -> false end,
        Exclusive = competing_query_is_rejected(Ops0, Table),
        PendingOptions = probe_value(Table, current_options),
        Server ! {Gate, release},
        Result = receive {Reply, Value} -> Value after 2000 -> error(query_timeout) end,
        await_down(Caller, CallerMonitor),
        await_down(Server, ServerMonitor),
        not Early andalso Exclusive andalso PendingOptions =/= Original andalso
            Result =:= {ok, ?OSC_11_RESPONSE} andalso
            probe_value(Table, current_options) =:= Original andalso
            not erlang:is_process_alive(Owner) andalso restored()
    after
        Server ! {Gate, release},
        finish_caller(Caller, CallerMonitor),
        finish_caller(Server, ServerMonitor)
    end.

blocked_restore_io_server(Table, Original, Parent, Gate) ->
    receive
        {io_request, From, ReplyAs, {setopts, Original}} ->
            Parent ! {Gate, restore_pending},
            receive {Gate, release} -> ok after 2000 -> error(restore_gate_timeout) end,
            true = ets:insert(Table, {current_options, Original}),
            From ! {io_reply, ReplyAs, ok};
        {io_request, From, ReplyAs, {setopts, Options}} ->
            true = ets:insert(Table, {current_options, Options}),
            From ! {io_reply, ReplyAs, ok},
            blocked_restore_io_server(Table, Original, Parent, Gate)
    after 2000 ->
        error(setopts_timeout)
    end.

osc_caller_exit_keeps_cleanup_owned() ->
    reset_probe(),
    Ops0 = fake_ops(terminal_options(), ?OSC_11_RESPONSE),
    Table = probe_table(),
    Parent = self(),
    Gate = make_ref(),
    Ops = maps:put(set_terminal_raw, fun(Mode) ->
        Parent ! {Gate, self()},
        receive {Gate, release} -> erlang:apply(maps:get(set_terminal_raw, Ops0), [Mode])
        after 2000 -> error(gate_timeout)
        end
    end, Ops0),
    {Caller, CallerMonitor} = spawn_monitor(fun() ->
        tty_ffi:query_background_with_ops(stdout, 100, Ops)
    end),
    Owner = receive {Gate, Pid} -> Pid after 1000 -> error(owner_timeout) end,
    OwnerMonitor = erlang:monitor(process, Owner),
    try
        exit(Caller, kill),
        await_down(Caller, CallerMonitor),
        Exclusive = competing_query_is_rejected(Ops0, Table),
        Owner ! {Gate, release},
        await_down(Owner, OwnerMonitor),
        Exclusive andalso restored() andalso
            not lists:any(fun
                ({write, _, _}) -> true;
                (_) -> false
            end, events()) andalso
            tty_ffi:query_background_with_ops(stdout, 100, Ops0) =:= {ok, ?OSC_11_RESPONSE}
    after
        Owner ! {Gate, release},
        finish_caller(Caller, CallerMonitor),
        erlang:demonitor(OwnerMonitor, [flush])
    end.

await_down(Pid, Monitor) ->
    receive {'DOWN', Monitor, process, Pid, _} -> ok
    after 2000 -> error(process_did_not_stop)
    end.

finish_caller(Pid, Monitor) ->
    case erlang:is_process_alive(Pid) of
        true -> exit(Pid, kill);
        false -> ok
    end,
    erlang:demonitor(Monitor, [flush]).

osc_real_tty_handles_bare_reply() ->
    case {os:type(), os:find_executable("script"), os:find_executable("erl")} of
        {{unix, Platform}, Script, Erl} when is_list(Script), is_list(Erl) ->
            Ebin = filename:dirname(code:which(tty_ffi)),
            ProbeEbin = filename:dirname(code:which(?MODULE)),
            Results = [
                pty_query_succeeds(Mode, Case, QueryKind, Platform, Script, Erl, Ebin, ProbeEbin)
                || Mode <- [noshell, interactive], Case <- [bel, st, light, timeout, malformed],
                   QueryKind <- [transport, public]
            ],
            lists:all(fun(Result) -> Result end, Results);
        {{unix, _}, _, _} -> false;
        _ -> true
    end.

pty_query_succeeds(Mode, Case, QueryKind, Platform, Script, Erl, Ebin, ProbeEbin) ->
    io:format("PTY case: ~p/~p/~p~n", [Mode, Case, QueryKind]),
    Eval = "Result = tty_ffi_contract_probe:pty_bare_reply_preserves_mode(" ++
        atom_to_list(Case) ++ "," ++ atom_to_list(QueryKind) ++
        "), io:format(\"PTY_RESULT=~p~n\",[Result]), halt().",
    StdlibEbin = filename:dirname(code:which('gleam@bool')),
    ErlArgs = case Mode of
        noshell -> ["-noshell", "-pa", Ebin, ProbeEbin, StdlibEbin, "-eval", Eval];
        interactive -> ["-pa", Ebin, ProbeEbin, StdlibEbin]
    end,
    Args = ["+S", "2:2", "+SDcpu", "1", "+SDio", "1" | ErlArgs],
    Port = open_port({spawn_executable, Script}, [
        binary, exit_status, use_stdio, stderr_to_stdout,
        {env, [{"TERM", "xterm"}]}, {args, script_args(Platform, Erl, Args)}
    ]),
    try
        Started = case Mode of
            noshell -> true;
            interactive ->
                case receive_until(Port, <<"1>">>, 5000, <<>>) of
                    {ok, _} -> erlang:port_command(Port, [Eval, "\n"]);
                    error -> false
                end
        end,
        Started andalso complete_pty_query(Port, Case)
    after
        catch erlang:port_close(Port)
    end.

complete_pty_query(Port, Case) ->
    case receive_until(Port, ?OSC_11_QUERY, 5000, <<>>) of
        {ok, _} ->
            case Case of
                timeout -> ok;
                _ ->
                    Response = pty_response(Case),
                    true = erlang:port_command(Port, <<Response/binary, "unread\n">>)
            end,
            case receive_until(Port, <<"PTY_QUERY_DONE">>, 5000, <<>>) of
                {ok, DoneOutput} ->
                    case Case of
                        timeout -> true = erlang:port_command(Port, <<"unread\n">>);
                        _ -> ok
                    end,
                    case receive_until(Port, <<"PTY_RESULT=true">>, 5000, DoneOutput) of
                        {ok, _} -> wait_for_exit(Port, 5000);
                        error -> false
                    end;
                error -> false
            end;
        error -> false
    end.

pty_response(bel) -> ?OSC_11_RESPONSE;
pty_response(st) -> <<27, "]11;rgb:ffff/0000/0000", 27, $\\>>;
pty_response(light) -> <<27, "]11;rgb:ff/ff/ff", 7>>;
pty_response(malformed) -> <<"malformed", 7>>.

pty_bare_reply_preserves_mode(Case, QueryKind) ->
    TtyName = string:trim(os:cmd("ps -o tty= -p " ++ os:getpid() ++ " 2>/dev/null")),
    true = valid_pty_name(TtyName),
    Device = filename:join("/dev", TtyName),
    Before = os:cmd("stty -g < " ++ Device ++ " 2>/dev/null"),
    OptionsBefore = io:getopts(),
    ReaderBefore = whereis(user_drv_reader),
    PortsBefore = lists:sort(erlang:ports()),
    MailBefore = element(2, erlang:process_info(self(), messages)),
    Stream = case Case of st -> stderr; light -> stdin; timeout -> stdin; _ -> stdout end,
    Result = case QueryKind of
        transport -> tty_ffi:query_background(Stream, 100);
        public -> tty:query_background(Stream)
    end,
    MailAfter = element(2, erlang:process_info(self(), messages)),
    PortsAfter = lists:sort(erlang:ports()),
    After = os:cmd("stty -g < " ++ Device ++ " 2>/dev/null"),
    OptionsAfter = io:getopts(),
    ReaderAfter = whereis(user_drv_reader),
    Expected = case {QueryKind, Case} of
        {public, bel} -> dark;
        {public, st} -> dark;
        {public, light} -> light;
        {public, _} -> unknown;
        {transport, timeout} -> {error, nil};
        {transport, _} -> {ok, pty_response(Case)}
    end,
    io:format("PTY_QUERY_DONE result=~w mode_restored=~w opts_restored=~w "
              "reader_preserved=~w ports_preserved=~w mailbox_preserved=~w~n",
        [Result, Before =:= After, OptionsBefore =:= OptionsAfter,
         ReaderBefore =:= ReaderAfter, PortsBefore =:= PortsAfter, MailBefore =:= MailAfter]),
    Unread = io:get_line(""),
    (Unread =:= "unread\n" orelse Unread =:= <<"unread\n">>) andalso
        Result =:= Expected andalso Before =/= [] andalso Before =:= After andalso
        OptionsBefore =:= OptionsAfter andalso ReaderBefore =:= ReaderAfter andalso
        PortsBefore =:= PortsAfter andalso MailBefore =:= MailAfter.

valid_pty_name([]) -> false;
valid_pty_name(Name) ->
    lists:all(fun(Segment) ->
        Segment =/= [] andalso Segment =/= "." andalso Segment =/= ".." andalso
            lists:all(fun(Char) ->
                (Char >= $a andalso Char =< $z) orelse
                (Char >= $A andalso Char =< $Z) orelse
                (Char >= $0 andalso Char =< $9) orelse lists:member(Char, "_-")
            end, Segment)
    end, string:split(Name, "/", all)).

script_args(darwin, Erl, Args) -> ["-q", "/dev/null", Erl | Args];
script_args(_, Erl, Args) ->
    Command = string:join([shell_quote(Arg) || Arg <- [Erl | Args]], " "),
    ["-q", "-c", Command, "/dev/null"].

shell_quote(Arg) ->
    "'" ++ lists:flatten(string:replace(Arg, "'", "'\\''", all)) ++ "'".

receive_until(Port, Marker, Timeout, Acc) ->
    receive_until_deadline(Port, Marker, erlang:monotonic_time(millisecond) + Timeout, Acc).

receive_until_deadline(Port, Marker, Deadline, Acc) ->
    case binary:match(Acc, Marker) of
        {_, _} -> {ok, Acc};
        nomatch ->
            Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
            receive
                {Port, {data, Data}} ->
                    receive_until_deadline(Port, Marker, Deadline, <<Acc/binary, Data/binary>>);
                {Port, {exit_status, _}} ->
                    io:format("PTY exited before ~p: ~ts~n", [Marker, Acc]),
                    error
            after Remaining ->
                io:format("PTY timed out before ~p: ~ts~n", [Marker, Acc]),
                error
            end
    end.

wait_for_exit(Port, Timeout) ->
    receive
        {Port, {exit_status, 0}} -> true;
        {Port, {exit_status, _}} -> false
    after Timeout -> false
    end.

terminal_options() ->
    [{echo, true}, {binary, false}, {encoding, unicode}, {log, none},
     {terminal, true}, {stdin, true}, {stdout, true}, {stderr, true}].

fake_ops(Options, Input) ->
    Table = ets:new(?MODULE, [ordered_set, public]),
    true = ets:insert(Table, [
        {sequence, 0}, {probe_input, Input}, {mode, saved_mode},
        {reader_paused, false}, {input_open, false}
    ]),
    put(probe_table, Table),
    #{
        getopts => fun(Device) -> record(Table, {getopts, Device}), Options end,
        isatty => fun(Key) ->
            record(Table, {isatty, Key}),
            operation_result(Table, isatty_result, false)
        end,
        get_reader => fun() -> record(Table, get_reader), {ok, fake_reader} end,
        pause_input => fun(Reader) ->
            record(Table, {pause_input, Reader}),
            true = ets:insert(Table, {reader_paused, true}),
            operation_result(Table, pause_input, ok)
        end,
        resume_input => fun(Reader) ->
            record(Table, {resume_input, Reader}),
            true = ets:insert(Table, {reader_paused, false}),
            operation_result(Table, resume_input, ok)
        end,
        get_terminal_mode => fun(Stream) ->
            record(Table, {get_terminal_mode, Stream}),
            {ok, {saved_mode, Stream}}
        end,
        set_terminal_raw => fun(Mode) ->
            record(Table, {set_terminal_raw, Mode}),
            true = ets:insert(Table, {mode, raw}),
            operation_result(Table, set_terminal_raw, ok)
        end,
        restore_terminal_mode => fun(Mode) ->
            record(Table, {restore_terminal_mode, Mode}),
            true = ets:insert(Table, {mode, saved_mode}),
            operation_result(Table, restore_terminal_mode, ok)
        end,
        open_input => fun({saved_mode, Stream}) ->
            record(Table, {open_input, Stream}),
            true = ets:insert(Table, {input_open, true}),
            {ok, {fake_input, Stream}}
        end,
        close_input => fun(InputHandle) ->
            record(Table, {close_input, InputHandle}),
            true = ets:insert(Table, {input_open, false}),
            operation_result(Table, close_input, ok)
        end,
        write => fun(InputHandle, Data) ->
            record(Table, {write, InputHandle, Data}),
            operation_result(Table, write, ok)
        end,
        read => fun(_InputHandle, Timeout) ->
            record(Table, {read, Timeout}),
            operation_result(Table, read, fun() -> fake_read(Table) end)
        end
    }.

operation_result(Table, Key, Default) ->
    case probe_value(Table, Key) of
        raise -> error(injected_failure);
        throws -> throw(injected_failure);
        exits -> exit(injected_failure);
        undefined when is_function(Default) -> Default();
        undefined -> Default;
        Result -> Result
    end.

fake_read(Table) ->
    case probe_value(Table, probe_input) of
        <<Byte, Rest/binary>> ->
            true = ets:insert(Table, {probe_input, Rest}),
            {ok, <<Byte>>};
        <<>> -> no_data
    end.

restored() ->
    probe_value(probe_table(), mode) =:= saved_mode andalso
        probe_value(probe_table(), reader_paused) =:= false andalso
        probe_value(probe_table(), input_open) =:= false andalso
        lists:last(events()) =:= {resume_input, fake_reader}.

remaining_input() -> probe_value(probe_table(), probe_input).

reset_probe() ->
    case erase(probe_table) of undefined -> ok; Table -> ets:delete(Table) end.

set_probe(Key, Value) -> true = ets:insert(probe_table(), {Key, Value}), ok.
record(Table, Event) ->
    Sequence = ets:update_counter(Table, sequence, 1),
    true = ets:insert(Table, {{event, Sequence}, Event}),
    ok.
events() -> [Event || {{event, _}, Event} <- ets:tab2list(probe_table())].
probe_table() -> get(probe_table).
probe_value(Table, Key) ->
    case ets:lookup(Table, Key) of [{Key, Value}] -> Value; [] -> undefined end.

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
    lists:foreach(fun({Stream, IsTty}) ->
        case IsTty of
            false ->
                {error, nil} = tty_ffi:query_background(Stream, 100),
                unknown = tty:query_background(Stream);
            true -> ok
        end
    end, lists:zip([stdin, stdout, stderr], Native)),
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
