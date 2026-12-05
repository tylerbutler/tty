// Test-only real-env scopes restore presence and values, including on failure.

@external(erlang, "tty_env_mutate_ffi", "with_env")
@external(javascript, "./env_mutate_ffi.mjs", "withEnv")
pub fn with_env(callback: fn() -> a) -> a

@external(erlang, "tty_ffi", "get_env")
@external(javascript, "./env_mutate_ffi.mjs", "getEnv")
pub fn get_env(name: String) -> Result(String, Nil)

// Only the deliberately failing assertion is caught; other failures propagate.
@external(erlang, "tty_env_mutate_ffi", "assertion_fails")
@external(javascript, "./env_mutate_ffi.mjs", "assertionFails")
pub fn assertion_fails(message: String, callback: fn() -> Nil) -> Bool

@target(erlang)
@external(erlang, "tty_env_mutate_ffi", "set_env")
fn do_set_env(name: String, value: String) -> Nil

@target(javascript)
@external(javascript, "./env_mutate_ffi.mjs", "setEnv")
fn do_set_env(name: String, value: String) -> Nil

@target(erlang)
@external(erlang, "tty_env_mutate_ffi", "unset_env")
fn do_unset_env(name: String) -> Nil

@target(javascript)
@external(javascript, "./env_mutate_ffi.mjs", "unsetEnv")
fn do_unset_env(name: String) -> Nil

pub fn set_env(name: String, value: String) -> Nil {
  do_set_env(name, value)
}

pub fn unset_env(name: String) -> Nil {
  do_unset_env(name)
}
