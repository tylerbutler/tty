-module(tty_env_mutate_ffi).
-export([set_env/2, unset_env/1, with_env/1, assertion_fails/2]).

with_env(Callback) ->
    Saved = [{Name, os:getenv(Name)}
             || Name <- ["NO_COLOR", "FORCE_COLOR", "COLORFGBG"]],
    try Callback()
    after
        lists:foreach(fun
            ({Name, false}) -> true = os:unsetenv(Name);
            ({Name, Value}) -> true = os:putenv(Name, Value)
        end, Saved)
    end.

assertion_fails(Message, Callback) ->
    try Callback() of
        _ -> false
    catch
        error:#{gleam_error := assert, message := Message} -> true
    end.

set_env(Name, Value) ->
    true = os:putenv(to_charlist(Name), to_charlist(Value)),
    nil.

unset_env(Name) ->
    true = os:unsetenv(to_charlist(Name)),
    nil.

to_charlist(Bin) when is_binary(Bin) ->
    unicode:characters_to_list(Bin).
