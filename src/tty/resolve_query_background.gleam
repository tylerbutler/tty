import gleam/bit_array
import gleam/bool
import gleam/result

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
  use <- bool.guard(when: !is_tty, return: 0)

  case query() {
    Ok(response) -> parse_response(response)
    Error(Nil) -> 0
  }
}

fn parse_response(response: String) -> Int {
  let length = response_length(response)
  use <- bool.guard(when: length < 18 || length > 25, return: 0)

  case bit_array.from_string(response) {
    <<
      "\u{1b}]11;rgb:":utf8,
      red:bytes-size(2),
      "/":utf8,
      green:bytes-size(2),
      "/":utf8,
      blue:bytes-size(2),
      terminator:bits,
    >> ->
      classify_channels(
        red: red,
        green: green,
        blue: blue,
        terminator: terminator,
        scale: 257,
      )
    <<
      "\u{1b}]11;rgb:":utf8,
      red:bytes-size(4),
      "/":utf8,
      green:bytes-size(4),
      "/":utf8,
      blue:bytes-size(4),
      terminator:bits,
    >> ->
      classify_channels(
        red: red,
        green: green,
        blue: blue,
        terminator: terminator,
        scale: 1,
      )
    _ -> 0
  }
}

fn classify_channels(
  red red: BitArray,
  green green: BitArray,
  blue blue: BitArray,
  terminator terminator: BitArray,
  scale scale: Int,
) -> Int {
  case terminator {
    <<7>> | <<27, 92>> ->
      result.unwrap(
        {
          use red <- result.try(parse_hex(red, 0))
          use green <- result.try(parse_hex(green, 0))
          use blue <- result.try(parse_hex(blue, 0))
          Ok(classify_luminance(
            red: red * scale,
            green: green * scale,
            blue: blue * scale,
          ))
        },
        0,
      )
    _ -> 0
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
    True -> 2
    False -> 1
  }
}
