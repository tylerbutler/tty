pub const unknown_rank = 0

pub const dark_rank = 1

pub const light_rank = 2

pub fn decode(
  rank: Int,
  unknown unknown_value: a,
  dark dark_value: a,
  light light_value: a,
) -> Result(a, Nil) {
  case rank {
    value if value == unknown_rank -> Ok(unknown_value)
    value if value == dark_rank -> Ok(dark_value)
    value if value == light_rank -> Ok(light_value)
    _ -> Error(Nil)
  }
}
