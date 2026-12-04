#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$root/build"
consumer=$(mktemp -d "$root/build/stdlib-compat.XXXXXX")
trap 'rm -rf -- "$consumer"' EXIT HUP INT TERM
mkdir "$consumer/src"

cat > "$consumer/src/compat.gleam" <<'EOF'
import tty

pub fn main() {
  let _ = tty.is_tty(tty.Stdout)
  let _ = tty.detect_color_level(tty.Stderr)
  let _ = tty.detect_background(tty.Stdout)
  Nil
}
EOF

for version in 0.40.0 0.41.0; do
  cat > "$consumer/gleam.toml" <<EOF
name = "compat"
version = "1.0.0"

[dependencies]
gleam_stdlib = "== $version"
tty = { path = "../.." }
EOF
  # Resolve afresh for each pin, with no root-package development dependencies.
  rm -f "$consumer/manifest.toml"
  (
    cd "$consumer"
    printf '\nBuilding downstream consumer with gleam_stdlib %s\n' "$version"
    gleam build --target erlang
    gleam build --target javascript
  )
done
