@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "invalid_env_name_returns_error")
fn invalid_env_name_returns_error() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "invalid_env_value_returns_error")
fn invalid_env_value_returns_error() -> Bool

@target(javascript)
@external(javascript, "./osc_transport_probe_ffi.mjs", "rejectsUnsupportedTransportsWithoutMutation")
fn rejects_unsupported_transports_without_mutation() -> Bool

@target(javascript)
@external(javascript, "./osc_transport_probe_ffi.mjs", "readsTerminatedResponsesAndRestoresMode")
fn reads_terminated_responses_and_restores_mode() -> Bool

@target(javascript)
@external(javascript, "./osc_transport_probe_ffi.mjs", "restoresModeOnEveryFailure")
fn restores_mode_on_every_failure() -> Bool

@target(javascript)
@external(javascript, "./osc_transport_probe_ffi.mjs", "receivesScheduledResponseInChildProcess")
fn receives_scheduled_response_in_child_process() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_non_tty_has_no_side_effects")
fn osc_non_tty_has_no_side_effects() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_stream_fallback")
fn osc_stream_fallback() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_success_restores_and_stops_at_terminator")
fn osc_success_restores_and_stops_at_terminator() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_timeout_is_bounded_and_restores")
fn osc_timeout_is_bounded_and_restores() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_failures_and_exception_restore")
fn osc_failures_and_exception_restore() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_response_deadline_and_operation_ordering")
fn osc_response_deadline_and_operation_ordering() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_caller_exit_keeps_cleanup_owned")
fn osc_caller_exit_keeps_cleanup_owned() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_blocked_cleanup_restores_before_return")
fn osc_blocked_cleanup_restores_before_return() -> Bool

@target(erlang)
@external(erlang, "tty_ffi_contract_probe", "osc_real_tty_handles_bare_reply")
fn osc_real_tty_handles_bare_reply() -> Bool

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

@target(erlang)
pub fn osc_non_tty_has_no_side_effects_test() {
  assert osc_non_tty_has_no_side_effects()
}

@target(erlang)
pub fn osc_stream_fallback_test() {
  assert osc_stream_fallback()
}

@target(erlang)
pub fn osc_success_restores_and_stops_at_terminator_test() {
  assert osc_success_restores_and_stops_at_terminator()
}

@target(erlang)
pub fn osc_timeout_is_bounded_and_restores_test() {
  assert osc_timeout_is_bounded_and_restores()
}

@target(erlang)
pub fn osc_failures_and_exception_restore_test() {
  assert osc_failures_and_exception_restore()
}

@target(erlang)
pub fn osc_response_deadline_and_operation_ordering_test() {
  assert osc_response_deadline_and_operation_ordering()
}

@target(erlang)
pub fn osc_caller_exit_keeps_cleanup_owned_test() {
  assert osc_caller_exit_keeps_cleanup_owned()
}

@target(erlang)
pub fn osc_blocked_cleanup_restores_before_return_test() {
  assert osc_blocked_cleanup_restores_before_return()
}

@target(erlang)
pub fn osc_real_tty_handles_bare_reply_test() {
  assert osc_real_tty_handles_bare_reply()
}

@target(javascript)
pub fn unsupported_js_osc_transports_do_not_mutate_terminal_test() {
  assert rejects_unsupported_transports_without_mutation()
}

@target(javascript)
pub fn js_osc_transport_reads_to_terminator_and_restores_mode_test() {
  assert reads_terminated_responses_and_restores_mode()
}

@target(javascript)
pub fn js_osc_transport_restores_mode_on_failure_test() {
  assert restores_mode_on_every_failure()
}

@target(javascript)
pub fn js_osc_transport_receives_scheduled_response_test() {
  assert receives_scheduled_response_in_child_process()
}
