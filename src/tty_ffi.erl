-module(tty_ffi).
-export([stdin_is_tty/0, stdout_is_tty/0, stderr_is_tty/0, get_env/1]).
%% Exported for contract testing only; not used from Gleam.
-export([env_value_to_result/1, tty_option_enabled/3]).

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
                case proplists:lookup(Key, Opts) of
                    {Key, Value} ->
                        Value =:= true;
                    none ->
                        case code:ensure_loaded(Probe) of
                            {module, Probe} ->
                                erlang:function_exported(Probe, isatty, 1)
                                    andalso Probe:isatty(Key) =:= true;
                            _ ->
                                false
                        end
                end;
            _ ->
                false
        end
    catch
        _:_ ->
            false
    end.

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
