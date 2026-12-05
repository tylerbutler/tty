import gleam/list
import tty.{
  Ansi256, Dark, Light, NoColor, Stderr, Stdin, Stdout, TrueColor, Unknown,
}
import tty/env_mutate

// End-to-end test of the real environment-variable FFI: this drives
// `tty.detect_color_level` through the production `get_env` (Erlang
// `os:getenv` / JS `process.env`) rather than an injected
// stub. NO_COLOR and FORCE_COLOR both override the TTY check, so the outcomes
// are deterministic whether or not the test runner is attached to a terminal.
pub fn detect_color_level_honors_real_env_test() {
  use <- env_mutate.with_env

  // NO_COLOR (non-empty) wins over everything else.
  env_mutate.unset_env("FORCE_COLOR")
  env_mutate.set_env("NO_COLOR", "1")
  assert tty.detect_color_level(Stdout) == NoColor

  // FORCE_COLOR overrides the TTY check; the level follows its value.
  env_mutate.unset_env("NO_COLOR")
  env_mutate.set_env("FORCE_COLOR", "2")
  assert tty.detect_color_level(Stdout) == Ansi256

  env_mutate.set_env("FORCE_COLOR", "3")
  assert tty.detect_color_level(Stdout) == TrueColor
}

pub fn detect_background_honors_real_env_test() {
  use <- env_mutate.with_env

  list.each([Stdin, Stdout, Stderr], fn(stream) {
    env_mutate.unset_env("COLORFGBG")
    assert tty.detect_background(stream) == Unknown

    list.each(
      [
        #("", Unknown),
        #("15;0", Dark),
        #("0;15", Light),
        #("15;default;8", Dark),
        #("malformed", Unknown),
      ],
      fn(scenario) {
        let #(value, expected) = scenario
        env_mutate.set_env("COLORFGBG", value)
        assert tty.detect_background(stream) == expected
      },
    )
  })
}

pub fn real_env_scope_restores_presence_and_values_even_on_failure_test() {
  use <- env_mutate.with_env
  let names = ["NO_COLOR", "FORCE_COLOR", "COLORFGBG"]
  let message = "expected environment restoration test failure"

  list.each([Ok("preexisting"), Ok(""), Error(Nil)], fn(original) {
    list.each(names, fn(name) {
      case original {
        Ok(value) -> env_mutate.set_env(name, value)
        Error(Nil) -> env_mutate.unset_env(name)
      }
    })

    let returned =
      env_mutate.with_env(fn() {
        list.each(names, env_mutate.unset_env)
        "callback result"
      })
    assert returned == "callback result"
    list.each(names, fn(name) {
      assert env_mutate.get_env(name) == original
    })

    assert env_mutate.assertion_fails(message, fn() {
      use <- env_mutate.with_env
      list.each(names, fn(name) { env_mutate.set_env(name, "changed") })
      assert env_mutate.get_env("NO_COLOR") == Error(Nil) as message
    })
    list.each(names, fn(name) {
      assert env_mutate.get_env(name) == original
    })
  })
}
