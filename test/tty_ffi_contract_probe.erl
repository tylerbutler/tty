-module(tty_ffi_contract_probe).
-export([invalid_env_name_returns_error/0, invalid_env_value_returns_error/0]).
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
