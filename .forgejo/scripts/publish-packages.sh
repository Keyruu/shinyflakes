#!/usr/bin/env bash
set -euo pipefail

# NikS3 includes local logs when it can read them; the cache is public.
if [[ -x /nix/var/log/nix/drvs ]]; then
  echo 'Refusing public upload: hide /nix/var/log/nix/drvs in the runner' >&2
  exit 1
fi

root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
output=$(nix build --no-accept-flake-config --print-out-paths \
  --out-link "$root/result" '.?submodules=1#public-cache')
niks3 push --pin public-packages "$output"
