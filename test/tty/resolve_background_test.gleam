import gleam/list
import tty.{Dark, Light, Unknown}
import tty/background_rank
import tty/resolve_background

// Helper: build an env-lookup function from a list of pairs.
fn env(pairs: List(#(String, String))) -> fn(String) -> Result(String, Nil) {
  fn(name) { list.key_find(pairs, name) }
}

fn resolve(env env: fn(String) -> Result(String, Nil)) -> tty.Background {
  case
    background_rank.decode(
      resolve_background.resolve_background(env: env),
      unknown: Unknown,
      dark: Dark,
      light: Light,
    )
  {
    Ok(background) -> background
    Error(Nil) ->
      panic as "resolver returned a rank outside the documented 0..2 range"
  }
}

pub fn dark_background_zero_test() {
  assert resolve(env: env([#("COLORFGBG", "15;0")])) == Dark
}

pub fn dark_background_six_test() {
  assert resolve(env: env([#("COLORFGBG", "1;6")])) == Dark
}

pub fn dark_background_eight_test() {
  assert resolve(env: env([#("COLORFGBG", "7;8")])) == Dark
}

pub fn light_background_seven_test() {
  assert resolve(env: env([#("COLORFGBG", "0;7")])) == Light
}

pub fn light_background_nine_test() {
  assert resolve(env: env([#("COLORFGBG", "0;9")])) == Light
}

pub fn light_background_fifteen_test() {
  assert resolve(env: env([#("COLORFGBG", "0;15")])) == Light
}

pub fn unset_colorfgbg_is_unknown_test() {
  assert resolve(env: env([])) == Unknown
}

pub fn empty_colorfgbg_is_unknown_test() {
  assert resolve(env: env([#("COLORFGBG", "")])) == Unknown
}

pub fn missing_semicolon_is_unknown_test() {
  assert resolve(env: env([#("COLORFGBG", "7")])) == Unknown
}

pub fn fg_bg_extra_dark_test() {
  assert resolve(env: env([#("COLORFGBG", "0;0;0")])) == Dark
}

pub fn three_field_numeric_uses_last_field_test() {
  assert resolve(env: env([#("COLORFGBG", "15;7;0")])) == Dark
}

pub fn rxvt_three_field_dark_test() {
  assert resolve(env: env([#("COLORFGBG", "15;default;0")])) == Dark
}

pub fn rxvt_three_field_light_test() {
  assert resolve(env: env([#("COLORFGBG", "0;default;7")])) == Light
}

pub fn whitespace_dark_background_test() {
  assert resolve(env: env([#("COLORFGBG", "0; 0 ")])) == Dark
}

pub fn whitespace_light_background_test() {
  assert resolve(env: env([#("COLORFGBG", "0; 7 ")])) == Light
}

pub fn out_of_range_high_background_is_unknown_test() {
  assert resolve(env: env([#("COLORFGBG", "0;16")])) == Unknown
}

pub fn out_of_range_negative_background_is_unknown_test() {
  assert resolve(env: env([#("COLORFGBG", "0;-1")])) == Unknown
}

pub fn non_numeric_background_is_unknown_test() {
  assert resolve(env: env([#("COLORFGBG", "0;x")])) == Unknown
}

pub fn malformed_field_counts_and_empty_foreground_are_unknown_test() {
  list.each([";0", ";7", ";default;0", "0;1;2;15", "0;1;2;0", "0;"], fn(value) {
    assert resolve(env: env([#("COLORFGBG", value)])) == Unknown
  })
}

pub fn background_requires_unsigned_ascii_digits_test() {
  list.each(
    ["0;-0", "0;+7", "0; -0 ", "0; +7 ", "0;\u{ff17}", "0;1 5"],
    fn(value) {
      assert resolve(env: env([#("COLORFGBG", value)])) == Unknown
    },
  )
}

pub fn foreground_and_middle_fields_do_not_change_background_test() {
  assert resolve(env: env([#("COLORFGBG", "default;0")])) == Dark
  assert resolve(env: env([#("COLORFGBG", "15;;7")])) == Light
}

pub fn padded_unsigned_background_is_valid_test() {
  assert resolve(env: env([#("COLORFGBG", "15; 00 ")])) == Dark
  assert resolve(env: env([#("COLORFGBG", "0;default; 015 ")])) == Light
}
