# TTY and ANSI color-support detection for Gleam

# === ALIASES ===
alias b := build
alias t := test
alias f := format
alias l := lint
alias c := clean
alias cl := change
alias changelog := changelog-preview

# Default recipe
default:
    @just --list

# === DEPENDENCIES ===

# Download project dependencies
deps:
    gleam deps download

# === BUILD ===

# Compile the project
build:
    gleam build

# Build with warnings as errors (both targets)
build-strict:
    gleam build --target erlang --warnings-as-errors
    gleam build --target javascript --warnings-as-errors

# === TESTING ===

# Run tests on both targets
test:
    gleam test --target erlang
    gleam test --target javascript

# Real PTY and independent file/pipe redirection contracts (Unix + Python 3)
test-pty:
    python3 scripts/test-erlang-tty.py

# === CODE QUALITY ===

# Format code
format:
    gleam format src test

# Check formatting without changes
format-check:
    gleam format --check src test

# Type check without building
check:
    gleam check

# Run linter (format check + glinter)
lint: format-check
    gleam run -m glinter

# === DOCUMENTATION ===

# Build API documentation
docs:
    gleam docs build
    node scripts/check-docs-metadata.mjs

# === CHANGELOG ===

# Create a new changelog entry
[positional-arguments]
change kind body:
    trellis changelog new --kind "$1" --body "$2"

# Preview unreleased version bumps without changing files
changelog-preview:
    trellis version plan

# Validate release configuration and changelog fragments
release-check:
    trellis doctor

# === MAINTENANCE ===

# Remove build artifacts
clean:
    rm -rf build

# === CI ===

# Full validation workflow (no file mutation)
ci: lint check build-strict test docs release-check

alias pr := ci
