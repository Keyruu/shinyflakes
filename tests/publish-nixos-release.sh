#!/usr/bin/env bash
set -euo pipefail

publisher=$(realpath "$(dirname "$0")/../packages/publish-nixos-release.sh")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
release=$work/releases
mkdir -p "$release/manifests"

git init -q --initial-branch main "$work/repo"
cd "$work/repo"
git config user.name Fixture
git config user.email fixture@example.test
git config commit.gpgsign false

commit() {
  git commit --allow-empty -qm "$1"
  git rev-parse HEAD
}

fixture() {
  local path=$work/nixos-system-${2:-shard}-fixture-$1
  mkdir -p "$path/bin"
  printf '#!/bin/sh\nexit 0\n' > "$path/bin/switch-to-configuration"
  chmod +x "$path/bin/switch-to-configuration"
  nix-store --add "$path"
}

# publish OUT REVISION [HOST]
publish() {
  bash "$publisher" "${3:-shard}" "$1" "$2" "$release"
}

check_manifest() {
  local host=${3:-shard}
  jq -e --arg rev "$1" --arg path "$2" --arg host "$host" \
    '.version == 1 and .hostname == $host and .rev == $rev and .store_path == $path and (.updated_at | fromdateiso8601 > 0)' \
    "$release/manifests/$host.json" >/dev/null
  test "$(readlink "$release/roots/$host/$1")" = "$2"
}

roots() {
  find "$release/roots/${1:-shard}" -maxdepth 1 -type l | wc -l
}

a=$(commit A)
out_a=$(fixture a)
publish "$out_a" "$a"
check_manifest "$a" "$out_a"

# Bad arguments: wrong host in the out path, short revision.
if publish "$(fixture a crystal)" "$a"; then exit 1; fi
if publish "$out_a" "${a:0:12}"; then exit 1; fi
check_manifest "$a" "$out_a"

b=$(commit B)
out_b=$(fixture b)
publish "$out_b" "$b"
check_manifest "$b" "$out_b"
out_crystal=$(fixture b crystal)
publish "$out_crystal" "$b" crystal
check_manifest "$b" "$out_crystal" crystal

# Out of order: a's build finishing late must not roll shard back.
publish "$(fixture late)" "$a"
check_manifest "$b" "$out_b"

# Rewritten history (force-push): the live revision is no longer an ancestor.
git checkout -q --detach "$a"
side=$(commit side)
out_side=$(fixture side)
publish "$out_side" "$side"
check_manifest "$side" "$out_side"
git checkout -q main
publish "$out_b" "$b"
check_manifest "$b" "$out_b"

# The live revision is missing from the clone altogether.
manifest=$release/manifests/shard.json
jq '.rev = "0123456789012345678901234567890123456789"' "$manifest" > "$work/gone.json"
cp "$work/gone.json" "$manifest"
publish "$out_side" "$side"
check_manifest "$side" "$out_side"
publish "$out_b" "$b"
check_manifest "$b" "$out_b"

# Unchanged system on a newer revision keeps the manifest.
c=$(commit C)
publish "$out_b" "$c"
check_manifest "$b" "$out_b"
test ! -L "$release/roots/shard/$c"

# Already published: a retry is a no-op.
publish "$out_b" "$b"
check_manifest "$b" "$out_b"

d=$(commit D)
out_d=$(fixture d)
publish "$out_d" "$d"
check_manifest "$d" "$out_d"
test ! -L "$release/roots/shard/$a"
test -L "$release/roots/shard/$b"
test "$(roots)" -eq 2
check_manifest "$b" "$out_crystal" crystal
printf 'Passed: publish, bad args, out of order, rewritten history, unchanged, retry, and independent host retention.\n'
