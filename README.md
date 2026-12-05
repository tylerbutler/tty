# tty

TTY, ANSI color-support, and terminal background detection for Gleam. Works on both Erlang and JavaScript targets.

[![Hex](https://img.shields.io/hexpm/v/tty)](https://hex.pm/packages/tty)
[![Docs](https://img.shields.io/badge/docs-hexdocs-blue)](https://hexdocs.pm/tty)

## Install

```sh
gleam add tty
```

## Usage

```gleam
import gleam/io
import tty.{Ansi256, Basic, NoColor, Stdout, TrueColor}

pub fn main() {
  case tty.is_tty(Stdout) {
    True -> io.println("interactive!")
    False -> io.println("piped or redirected")
  }

  case tty.detect_color_level(Stdout) {
    NoColor -> io.println("plain text")
    Basic -> io.println("16 colors")
    Ansi256 -> io.println("256 colors")
    TrueColor -> io.println("24-bit color")
  }
}
```

These examples use `Stdout`, but CLIs that write data on stdout and
diagnostics on stderr usually want to check `Stderr` instead — e.g.
`tty.is_tty(Stderr)` to decide whether to color a progress bar or log
output while stdout is being piped elsewhere.

## Color resolution rules

`detect_color_level(stream)` probes TTY status only if neither environment
override determines the result. It evaluates in order (first match wins):

1. `NO_COLOR` set to any non-empty value → `NoColor`
2. `FORCE_COLOR` set (overrides the TTY check) →
   `0`/`false`=`NoColor`, `2`=`Ansi256`, `3`=`TrueColor`,
   `""`/`1`/`true`/unknown=`Basic` (case-insensitive)
3. Stream is not a TTY → `NoColor`
4. `TERM=dumb` → `NoColor`
5. `COLORTERM` is `truecolor` or `24bit` (case-insensitive) → `TrueColor`
6. `TERM` contains `256` → `Ansi256`
7. `CI` set → `Basic`
8. Default (unknown TTY with no color hints) → `NoColor`

The default in rule 8 errs on the side of safety: emitting ANSI escapes to
a terminal that may not handle them is worse than rendering plain text.
Set `FORCE_COLOR=1` (or any other supported value) to opt in explicitly.

Honors the [`NO_COLOR`](https://no-color.org) standard and uses a precedence model inspired by [`chalk/supports-color`](https://github.com/chalk/supports-color).

Notes:

- `TERM=dumb` is matched exactly (`dumb`).
- `TERM` containing `256` yields `Ansi256`.
- `CI` is treated as enabled if the variable is set to any value.
- `CI` alone does not enable color on non-TTY streams; rule 3 wins first.

## Background detection

`detect_background(stream)` reports whether the terminal has a `Light` or `Dark`
background, or `Unknown` when it cannot tell. It reads the `COLORFGBG`
environment variable (set by terminals such as rxvt and konsole) and inspects
the background palette index. The signal is environment-wide: `stream` is
accepted for API symmetry but does not affect the result, and detection does
not gate on `is_tty(stream)`. Piped output can therefore still return `Light`
or `Dark` when `COLORFGBG` provides a valid signal.

`COLORFGBG` is `fg;bg` or, in rxvt's extended form, `fg;xpm;bg`.
Exactly two or three fields and a nonempty foreground are
required. The last field must be an unsigned ASCII decimal index, after
trimming surrounding background whitespace:

- `0`–`6` or `8` → `Dark`
- `7` or `9`–`15` → `Light`
- unset, malformed, or out of range → `Unknown`

Detection is conservative: it only reports `Light`/`Dark` on a clear signal and
never guesses from `TERM`. Most terminals do not set `COLORFGBG`, so `Unknown`
is common — consumers should apply their own default (a common choice is to
treat `Unknown` as `Dark`) or accept an explicit override.

```gleam
import tty.{Dark, Light, Stdout, Unknown, detect_background}

case detect_background(Stdout) {
  Light -> render_for_light_background()
  Dark -> render_for_dark_background()
  Unknown -> render_default_theme()
}
```

## Public API guidance

### Opt-in background queries

`query_background(stream)` sends OSC 11 and classifies the terminal's RGB
response as `Light` or `Dark`. Unlike `detect_background`, it performs terminal
I/O: it writes to the selected stream and temporarily reads input in raw mode.
Use it only while input is **exclusive and idle**, not alongside a prompt or
another reader. Bytes after a response terminator remain unread. JavaScript
returns ordinary prefix input to its input buffer; Erlang may consume it.
Arbitrary interleaved typing and late replies are **not** guaranteed lossless.

Response acquisition is bounded to **100 ms after the synchronous query write
completes**. Setup, writing, and confirmed cleanup are outside that budget, so
total call time can exceed 100 ms. The transport retains ownership until
cleanup is confirmed. Ordinary unsupported configurations, timeouts, and
malformed responses return `Unknown`; non-TTY streams return it immediately,
without querying. A permanent JavaScript cleanup failure instead throws an
explicit error and retains a poisoned lease that disables further queries.
It is not hidden as a safe `Unknown`.

```gleam
import tty.{Dark, Light, Stdout, Unknown, query_background}

case query_background(Stdout) {
  Light -> render_for_light_background()
  Dark -> render_for_dark_background()
  Unknown -> render_default_theme()
}
```

The active query is qualified on **Linux**, with OTP 26-28 and Node 20+
(including 20.0.0 and 20.15.0). macOS and FreeBSD are capability-gated but
unqualified; other platforms are unsupported. It requires a foreground
controlling terminal shared by stdin and the selected stream, safe native
raw-mode access, and available `ps`/`stty` facilities. Missing capabilities
return `Unknown` before terminal mutation. Prefer `detect_background` when
environment-only detection is sufficient; its behavior is unchanged.

### Stable surface

For 1.x, this module intentionally exposes a small stable surface:

- `is_tty`
- `detect_color_level`
- `color_level_at_least`
- `color_level_compare`
- `detect_background`
- `query_background`
- `Stream`
- `ColorLevel`
- `Background`

`ColorLevel` is intentionally closed for 1.x (`NoColor`, `Basic`, `Ansi256`,
`TrueColor`) to keep matching behavior predictable. Compare levels with
`color_level_at_least` or `color_level_compare` rather than relying on any
numeric rank; the integer mapping is an internal implementation detail.

`Background` is likewise closed for 1.x (`Light`, `Dark`, `Unknown`).

`detect_background` remains environment-only. Terminal querying is available
only through the explicit `query_background` API.

You can also gate behavior on the detected level without matching every
variant:

```gleam
import tty.{Ansi256, Stdout, color_level_at_least, detect_color_level}

let level = detect_color_level(Stdout)
case color_level_at_least(actual: level, at_least: Ansi256) {
  True -> render_256_color()
  False -> render_basic()
}
```

For finer-grained ordering, `color_level_compare` returns a `gleam/order`
`Order`, so it composes with `list.sort`, `order.reverse`, and friends:

```gleam
import gleam/order
import tty.{Ansi256, Basic, color_level_compare}

color_level_compare(Basic, Ansi256)
// -> order.Lt
```

## Runtime compatibility and fallback behavior

Supported runtimes:

- **Erlang target:** OTP ≥ 26
- **JavaScript target:** Node ≥ 20 (or compatible runtime with `process.*`)

On Erlang, OTP 27+ supplies per-stream TTY options. OTP 26 uses a
capability-checked `prim_tty:isatty/1` fallback for missing options, probing
each stream independently. Failed or unavailable probes return `False`.

In JavaScript runtimes without `process` (for example, browser or Worker
contexts), this library degrades safely:

- `is_tty(_)` returns `False`
- env vars are treated as unset
- `detect_color_level(_)` resolves to `NoColor`
- `detect_background(_)` resolves to `Unknown`
- `query_background(_)` resolves to `Unknown` without loading native modules

If `process` provides streams but no `process.env`, environment variables
are still treated as unset, but stream status is independent. For example,
with `process = { stdout: { isTTY: true } }`:

- `is_tty(Stdout)` returns `True`
- `detect_color_level(Stdout)` returns `NoColor`
- `detect_background(Stdout)` returns `Unknown`

## Requirements

- Gleam ≥ 1.11
- Erlang/OTP and Node versions tested in CI:
  - OTP (Erlang target): 26, 27, 28
  - Node (JavaScript target): 20, 22, 24

## Troubleshooting

- **Getting `NoColor` unexpectedly:** check `NO_COLOR`, whether the stream is
  a TTY, and whether `TERM` is set to `dumb`.
- **Need color in CI/non-TTY contexts:** set `FORCE_COLOR=1`, `2`, or `3`.
- **Expected CI color but got none:** `CI` only supplies basic color after
  the TTY check and higher-priority rules. For piped or redirected CI output,
  set `FORCE_COLOR=1`, `2`, or `3`; non-empty `NO_COLOR` still takes precedence.

For contributor setup, testing, and release workflow details, see [DEV.md](DEV.md).

## License

Dual licensed under either of

- MIT License ([LICENSE-MIT](LICENSE-MIT))
- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE))

at your option.
