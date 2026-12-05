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
    Ok("") | Error(Nil) -> rank.unknown_rank
    Ok(value) -> resolve_colorfgbg(value)
  }
}

// COLORFGBG is `fg;bg` or, in rxvt's extended form, `fg;xpm;bg`.
fn resolve_colorfgbg(value: String) -> Int {
  case string.split(value, ";") {
    [fg, bg] | [fg, _, bg] if fg != "" -> classify_background(string.trim(bg))
    _ -> rank.unknown_rank
  }
}

fn classify_background(bg: String) -> Int {
  use <- bool.guard(
    when: bg == "" || !is_unsigned_decimal(bit_array.from_string(bg)),
    return: rank.unknown_rank,
  )

  case int.parse(bg) {
    Ok(bg) if bg >= 0 && bg <= 6 -> rank.dark_rank
    Ok(8) -> rank.dark_rank
    Ok(7) -> rank.light_rank
    Ok(bg) if bg >= 9 && bg <= 15 -> rank.light_rank
    Ok(_) | Error(Nil) -> rank.unknown_rank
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
