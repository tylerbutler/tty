pub const unknown = 0

pub const dark = 1

pub const light = 2

pub fn decode(
  rank: Int,
  unknown unknown_value: a,
  dark dark_value: a,
  light light_value: a,
) -> Result(a, Nil) {
  case rank {
    value if value == unknown -> Ok(unknown_value)
    value if value == dark -> Ok(dark_value)
    value if value == light -> Ok(light_value)
    _ -> Error(Nil)
  }
}
