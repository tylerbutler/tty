import gleam/bit_array
import gleam/bool
import gleam/result
import tty/background_rank as rank

// JS string.byte_size encodes the entire input. Code-unit length is O(1) and
// bounds the UTF-8 conversion below; valid responses are ASCII on both targets.
@external(erlang, "erlang", "byte_size")
@external(javascript, "../tty_ffi.mjs", "responseLength")
fn response_length(response: String) -> Int

/// Internal OSC 11 background-query resolution logic.
///
/// Returns a stable rank (`0..2`) where:
/// - `0` => Unknown
/// - `1` => Dark
/// - `2` => Light
pub fn resolve_query_background(
  is_tty is_tty: Bool,
  query query: fn() -> Result(String, Nil),
) -> Int {
  use <- bool.guard(when: !is_tty, return: rank.unknown_rank)

  case query() {
    Ok(response) -> parse_response(response)
    Error(Nil) -> rank.unknown_rank
  }
}

fn parse_response(response: String) -> Int {
  case response_length(response) {
    18 | 19 -> parse_channels(response: response, width: 2, scale: 257)
    24 | 25 -> parse_channels(response: response, width: 4, scale: 1)
    _ -> rank.unknown_rank
  }
}

fn parse_channels(
  response response: String,
  width width: Int,
  scale scale: Int,
) -> Int {
  case bit_array.from_string(response) {
    <<
      "\u{1b}]11;rgb:":utf8,
      red:bytes-size(width),
      "/":utf8,
      green:bytes-size(width),
      "/":utf8,
      blue:bytes-size(width),
      terminator:bits,
    >>
      if terminator == <<7>> || terminator == <<27, 92>>
    ->
      case parse_hex(red, 0), parse_hex(green, 0), parse_hex(blue, 0) {
        Ok(red), Ok(green), Ok(blue) ->
          classify_luminance(
            red: red * scale,
            green: green * scale,
            blue: blue * scale,
          )
        _, _, _ -> rank.unknown_rank
      }
    _ -> rank.unknown_rank
  }
}

fn parse_hex(channel: BitArray, value: Int) -> Result(Int, Nil) {
  case channel {
    <<>> -> Ok(value)
    <<digit, rest:bits>> -> {
      let digit = case digit {
        digit if digit >= 48 && digit <= 57 -> Ok(digit - 48)
        digit if digit >= 65 && digit <= 70 -> Ok(digit - 55)
        digit if digit >= 97 && digit <= 102 -> Ok(digit - 87)
        _ -> Error(Nil)
      }
      use digit <- result.try(digit)
      parse_hex(rest, value * 16 + digit)
    }
    _ -> Error(Nil)
  }
}

fn classify_luminance(red red: Int, green green: Int, blue blue: Int) -> Int {
  // Rec. 601 perceived luminance weights, with channels normalized to 16-bit.
  // A luminance of at least 50% (`0x8000`) is considered a light background.
  let weighted_luminance = red * 299 + green * 587 + blue * 114
  let light_threshold = 32_768 * 1000

  case weighted_luminance >= light_threshold {
    True -> rank.light_rank
    False -> rank.dark_rank
  }
}
