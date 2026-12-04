@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "invalid_env_name_returns_error")
fn invalid_env_name_returns_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "invalid_env_value_returns_error")
fn invalid_env_value_returns_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "incomplete_env_name_returns_error")
fn incomplete_env_name_returns_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "incomplete_env_value_returns_error")
fn incomplete_env_value_returns_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "forbidden_env_names_return_error")
fn forbidden_env_names_return_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "tty_options_and_fallback")
fn tty_options_and_fallback() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "tty_failures_return_false")
fn tty_failures_return_false() -> Bool

@target(erlang)
pub fn tty_options_and_fallback_test() {
  assert tty_options_and_fallback()
}

@target(erlang)
pub fn tty_failures_return_false_test() {
  assert tty_failures_return_false()
}

@target(erlang)
pub fn invalid_env_name_returns_error_test() {
  assert invalid_env_name_returns_error()
}

@target(erlang)
pub fn invalid_env_value_returns_error_test() {
  assert invalid_env_value_returns_error()
}

@target(erlang)
pub fn incomplete_env_name_returns_error_test() {
  assert incomplete_env_name_returns_error()
}

@target(erlang)
pub fn incomplete_env_value_returns_error_test() {
  assert incomplete_env_value_returns_error()
}

@target(erlang)
pub fn forbidden_env_names_return_error_test() {
  assert forbidden_env_names_return_error()
}

@target(javascript)
pub fn erlang_ffi_contract_tests_are_not_available() -> Nil {
  Nil
}
