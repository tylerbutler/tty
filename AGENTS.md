# Copilot instructions for `tty`

## Build, test, and lint commands

- Build: `just build` (or `gleam build`)
- Format: `just format` (or `gleam format src test`)
- Lint (format check + glinter): `just lint` (or `gleam format --check src test` followed by `gleam run -m glinter`)
- Docs + target metadata check: `just docs` (or `gleam docs build` followed by `node scripts/check-docs-metadata.mjs`)
- Release checks: `just release-check` (or `trellis doctor`)
- Full validation: `just ci` (runs format check, glinter, type check, strict builds and tests on both targets, docs metadata validation, and release checks without formatting files)

Tests run on both targets and should stay green on both:

- `gleam test --target erlang`
- `gleam test --target javascript`

Unitest discovers public zero-argument `*_test` functions and runs them
sequentially in seeded random order. Use native Gleam assertions.

Run a single test file:

- `gleam test --target erlang -- test/tty/resolve_color_level_test.gleam`
- `gleam test --target javascript -- test/tty/resolve_color_level_test.gleam`

(`test/tty/smoke_test.gleam` and `test/tty/color_level_helpers_test.gleam`
can be run the same way.)

Run one test or reproduce an order:

- `gleam test --target erlang -- --test tty/resolve_color_level_test.no_color_disables_everything_test`
- `gleam test --target javascript -- --seed 123`

## High-level architecture

- `src/tty.gleam` is the public API surface (`Stream`, `ColorLevel`, `Background`, `is_tty`, `detect_color_level`, `detect_background`, `query_background`, and color comparison helpers). Rank converters are private.
- `src/tty/resolve_color_level.gleam` contains the pure color-resolution decision logic. It takes a lazy `is_tty` callback + an env lookup function and returns an internal rank (`0..3`) that `src/tty.gleam` maps to `ColorLevel`. Environment overrides skip TTY probing.
- `src/tty/resolve_background.gleam` resolves the environment-wide `COLORFGBG` signal without a TTY gate. `src/tty/background_rank.gleam` shares internal background ranks (`0..2`) and decoding.
- `src/tty/resolve_query_background.gleam` is the internal OSC 11 response parser/resolver, tested with an injected query callback. The opt-in public `query_background` API uses the FFI transports and retains their cleanup guarantees; `detect_background` remains environment-only. The 100 ms budget starts after the query write and bounds only response acquisition, not setup or confirmed cleanup.
- Platform-specific runtime probing is isolated in FFI:
  - Erlang: `src/tty_ffi.erl`
  - JavaScript: `src/tty_ffi.mjs`
- Test strategy is split by concern:
  - Color rules/precedence and lazy TTY probing: `test/tty/resolve_color_level_test.gleam` (pure, dependency-injected callbacks)
  - Strict `COLORFGBG` parsing: `test/tty/resolve_background_test.gleam`
  - Internal OSC 11 parsing, TTY gating, and luminance: `test/tty/resolve_query_background_test.gleam`
  - Public helper ordering/mapping: `test/tty/color_level_helpers_test.gleam`
  - Runtime/FFI smoke checks: `test/tty/smoke_test.gleam`
  - FFI value/probe contracts: `test/tty/ffi_contract_test.gleam` + target-specific FFI files
  - Real environment integration and restoration: `test/tty/ffi_env_test.gleam` + `test/tty/env_mutate.gleam` and target-specific FFI files
  - JavaScript missing-process/env and restricted-runtime fallbacks: `test/tty/noprocess_test.gleam` + `test/tty/noprocess_probe_ffi.mjs`
  - Erlang real PTY and independent stream redirection: `scripts/test-erlang-tty.py`
  - Probe helpers for env lookup order assertions: `test/tty/env_probe.gleam` + target-specific FFI files

## Key repository conventions

- Treat `src/tty.gleam` as the stable 1.x contract. `ColorLevel` (`NoColor`, `Basic`, `Ansi256`, `TrueColor`) and `Background` (`Light`, `Dark`, `Unknown`) are intentionally closed. Numeric ranks and their mappings are private implementation details, not public contracts; use the public color comparison helpers.
- Keep color resolution precedence aligned with the documented rules in `README.md` and with tests in `test/tty/resolve_color_level_test.gleam`. In particular, default unknown TTY behavior (no hints) is `NoColor`.
- Preserve target parity: behavior changes in runtime probing or env handling should be reflected in both `src/tty_ffi.erl` and `src/tty_ffi.mjs`, then validated on both targets.
- JavaScript runtime fallback is intentionally defensive: missing `process` means no TTY and unset env; missing `process.env` means unset env but does not change stream TTY status. Both yield `NoColor` and `Unknown` from color/background detection without throwing.
- Use published Trellis 1.3.0 for releases. Add TOML fragments for user-facing changes with `just change <kind> <body>` under `.changes/unreleased/`; development-only changes need no entry. Keep the kind/bump rules in `gleam.toml`, especially `Changed = patch`.
- Follow `DEV.md` for the native release workflow. Keep the current package version until the `release/pending` PR merges; automation publishes that approved merge commit to Hex before recording its immutable `v{version}` tag and GitHub release. RC promotion requires an explicit request.
