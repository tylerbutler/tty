# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## v1.3.0 - 2026-12-05

### Added

- Add opt-in query_background(stream) using OSC 11, with non-TTY fallback and a 100 ms response-acquisition deadline after the query write. Environment-only detect_background remains unchanged.

### Fixed

- Return unset for malformed or invalid Erlang environment lookups, and safely handle unavailable JavaScript runtime access while requiring true TTY flags.
- Restore gleam_stdlib 0.40.0 and 0.41.0 compatibility for the public background query API without changing terminal cleanup or fallback behavior.
- Restore builds with gleam_stdlib 0.40.0 and 0.41.0 and bound OSC 11 parsing to byte-exact ASCII responses, rejecting malformed Unicode consistently on Erlang and JavaScript.
- Restore independent stdin, stdout, and stderr TTY detection on Erlang/OTP 26 with a capability-checked fallback.
- Reject malformed COLORFGBG field counts, empty foregrounds, and signed or non-ASCII background indices while preserving valid two- and three-field forms.

### Performance

- Skip stream TTY probing in detect_color_level when non-empty NO_COLOR or any set FORCE_COLOR value determines color support.

## v1.2.0 - 2026-11-08

### Added

- A strict, target-independent OSC 11 response resolver for opt-in terminal background queries. It accepts exact BEL- or ST-terminated replies with uniform 8-bit or 16-bit RGB channels, classifies them by perceived luminance, and safely returns Unknown for non-TTY streams, query errors, and malformed responses.

### Fixed

- JavaScript support metadata now correctly reports `detect_color_level` and
`detect_background` as runnable on JavaScript. Their JavaScript environment
lookup FFI now returns a typed `Result` directly instead of using a
target-gated `Dynamic` bridge that the Gleam docs analyzer misclassified.

### Dependencies

- Update locked dependencies to the latest compatible releases, including Gleam stdlib 1.0.5 and glinter 2.19.2. The public dependency range and runtime API are unchanged.

## v1.1.1 - 2026-06-18


### Fixed

- `detect_background` now reads the background palette index from the **last**
`;`-separated field of `COLORFGBG` instead of the second, matching the
convention used by rxvt and vim. The common two-field form (`fg;bg`) behaves
the same; rxvt's three-field form (`fg;xpm;bg`, emitted when a background
image or transparency is in use) is now detected correctly instead of
returning `Unknown` or the wrong background.

## v1.1.0 - 2026-06-05


### Added

- Terminal background detection via `detect_background/1`, which reports whether
a stream's terminal has a `Light` or `Dark` background, or `Unknown` when it
cannot be determined. Detection reads the `COLORFGBG` environment variable
(set by terminals such as rxvt and konsole) and is conservative: it only
reports `Light`/`Dark` on a clear signal, so `Unknown` is common and callers
should supply their own default.

Adds the `Background` type (`Light`, `Dark`, `Unknown`), intentionally closed
for 1.x like `ColorLevel`. Works on both the Erlang and JavaScript targets and
degrades to `Unknown` when `process`/`process.env` is unavailable on
JavaScript.

## v1.0.0 - 2026-05-28


### MajorRelease

- Initial stable release.

Provides `is_tty/1` for TTY detection on stdout/stderr and
`detect_color_level/1` for resolving terminal color support, on both the
Erlang and JavaScript targets.

Public API: `Stream`, `ColorLevel` (`NoColor`, `Basic`, `Ansi256`,
`TrueColor`), `is_tty/1`, `detect_color_level/1`,
`color_level_at_least/2` (labels: `actual:`, `at_least:`), and
`color_level_compare/2`, which returns a `gleam/order` `Order`. Levels are
compared via these helpers; the numeric rank is an internal implementation
detail and is not part of the public API.

Color resolution follows the documented precedence rules in `README.md`;
the JavaScript runtime degrades safely when `process`/`process.env` are
unavailable.

Requires `gleam_stdlib >= 0.40.0 and < 2.0.0`.


## v0.1.0 - 2026-05-25
