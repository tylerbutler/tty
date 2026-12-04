import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/string
import tty/background_rank as rank

/// Internal terminal background resolution logic.
///
/// Returns a stable rank (`0..2`) where:
/// - `0` => Unknown
/// - `1` => Dark
/// - `2` => Light
pub fn resolve_background(env env: fn(String) -> Result(String, Nil)) -> Int {
  case env("COLORFGBG") {
    Ok("") | Error(Nil) -> rank.unknown
    Ok(value) -> resolve_colorfgbg(value)
  }
}

// COLORFGBG is `fg;bg` or, in rxvt's extended form, `fg;xpm;bg`.
fn resolve_colorfgbg(value: String) -> Int {
  case string.split(value, ";") {
    [fg, bg] | [fg, _, bg] if fg != "" -> classify_background(string.trim(bg))
    _ -> rank.unknown
  }
}

fn classify_background(bg: String) -> Int {
  use <- bool.guard(
    when: bg == "" || !is_unsigned_decimal(bit_array.from_string(bg)),
    return: rank.unknown,
  )

  case int.parse(bg) {
    Ok(bg) if bg >= 0 && bg <= 6 -> rank.dark
    Ok(8) -> rank.dark
    Ok(7) -> rank.light
    Ok(bg) if bg >= 9 && bg <= 15 -> rank.light
    Ok(_) | Error(Nil) -> rank.unknown
  }
}

fn is_unsigned_decimal(value: BitArray) -> Bool {
  case value {
    <<>> -> True
    <<digit, rest:bits>> if digit >= 48 && digit <= 57 ->
      is_unsigned_decimal(rest)
    _ -> False
  }
}
