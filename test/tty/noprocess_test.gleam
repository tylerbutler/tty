@target(javascript)
import gleam/list
@target(javascript)
import tty.{NoColor, Stderr, Stdin, Stdout, Unknown}

@target(javascript)
@external(javascript, "./noprocess_probe_ffi.mjs", "withUnavailableProcess")
fn with_unavailable_process(callback: fn(Bool) -> Nil) -> Nil

@target(javascript)
@external(javascript, "./noprocess_probe_ffi.mjs", "degradesWithoutProcess")
fn degrades_without_process() -> Bool

@target(javascript)
@external(javascript, "./noprocess_probe_ffi.mjs", "streamUsesStrictBoolean")
fn stream_uses_strict_boolean() -> Bool

@target(javascript)
@external(javascript, "./noprocess_probe_ffi.mjs", "degradesWhenRuntimeAccessThrows")
fn degrades_when_runtime_access_throws() -> Bool

@target(javascript)
@external(javascript, "./noprocess_probe_ffi.mjs", "envLookupPreservesStringContract")
fn env_lookup_preserves_string_contract() -> Bool

// Verifies the documented JS fallback: in a runtime without `process`/
// `process.env`, env lookups are treated as unset and `is_tty` returns False
// instead of throwing. This is the main reason the JS FFI guards exist.
@target(javascript)
pub fn js_ffi_degrades_when_process_absent_test() {
  assert degrades_without_process()
}

@target(javascript)
pub fn js_public_detection_degrades_without_process_or_env_test() {
  use expected_tty <- with_unavailable_process
  list.each([Stdin, Stdout, Stderr], fn(stream) {
    assert tty.is_tty(stream) == expected_tty
    assert tty.detect_color_level(stream) == NoColor
    assert tty.detect_background(stream) == Unknown
  })
}

@target(javascript)
pub fn js_ffi_stream_uses_strict_boolean_test() {
  assert stream_uses_strict_boolean()
}

@target(javascript)
pub fn js_ffi_degrades_when_runtime_access_throws_test() {
  assert degrades_when_runtime_access_throws()
}

@target(javascript)
pub fn js_ffi_env_lookup_preserves_string_contract_test() {
  assert env_lookup_preserves_string_contract()
}

@target(erlang)
pub fn js_no_process_probe_is_not_available() -> Nil {
  Nil
}
