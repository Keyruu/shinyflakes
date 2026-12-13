#!/usr/bin/env bash
set -euo pipefail

publisher=$(realpath "$(dirname "$0")/../packages/publish-nixos-release.sh")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
release=$work/releases
mkdir -p "$work/bin" "$release/manifests"

# Stub the build and HTTPS verification, but register real Nix GC roots.
cat > "$work/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case $1 in
  build)
    [[ $3 == --out-link && $6 == ".?submodules=1#nixosConfigurations.$TARGET.config.system.build.toplevel" ]]
    [[ ${BUILD_FAIL:-} != 1 ]]
    nix-store --realise --add-root "$4" "$OUTPUT" >/dev/null
    if [[ -n ${ADVANCE:-} ]]; then git push -q origin "$ADVANCE:refs/heads/main"; fi
    printf '%s\n' "$OUTPUT"
    ;;
  store)
    [[ $2 == verify && $4 == https://cache.test && ${VERIFY_FAIL:-} != 1 ]]
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$work/bin/nix"
export PATH="$work/bin:$PATH"

git init -q --bare --initial-branch main "$work/origin"
git init -q --initial-branch main "$work/repo"
cd "$work/repo"
git config user.name Fixture
git config user.email fixture@example.test
git config commit.gpgsign false
git remote add origin "$work/origin"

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

publish() {
  TARGET=${1:-shard} bash "$publisher" "${1:-shard}" "$release" https://cache.test
}

check_manifest() {
  local host=${3:-shard}
  jq -e --arg rev "$1" --arg path "$2" --arg host "$host" \
    '.version == 1 and .hostname == $host and .rev == $rev and .store_path == $path and (.updated_at | fromdateiso8601 > 0)' \
    "$release/manifests/$host.json" >/dev/null
  test "$(readlink "$release/roots/$host/$1")" = "$2"
}

a=$(commit A)
git push -q origin HEAD:refs/heads/main
out_a=$(fixture a)
OUTPUT=$out_a publish
check_manifest "$a" "$out_a"

b=$(commit B)
OUTPUT= BUILD_FAIL=1 publish
check_manifest "$a" "$out_a"
git push -q origin HEAD:refs/heads/main
out_b=$(fixture b)
if OUTPUT=$out_b BUILD_FAIL=1 publish; then exit 1; fi
if OUTPUT=$out_b VERIFY_FAIL=1 publish; then exit 1; fi
check_manifest "$a" "$out_a"
test ! -L "$release/roots/shard/$b"
OUTPUT=$out_b publish
check_manifest "$b" "$out_b"
out_crystal=$(fixture b crystal)
OUTPUT=$out_crystal publish crystal
check_manifest "$b" "$out_crystal" crystal

after_b=$(commit C)
git push -q origin HEAD:refs/heads/main
d=$(commit D)
git checkout -q --detach "$after_b"
OUTPUT=$(fixture c) ADVANCE=$d publish
check_manifest "$b" "$out_b"
test ! -L "$release/roots/shard/$after_b"

git checkout -q --detach "$d"
out_d=$(fixture d)
OUTPUT=$out_d publish
OUTPUT= BUILD_FAIL=1 publish
check_manifest "$d" "$out_d"
test ! -L "$release/roots/shard/$a"
test -L "$release/roots/shard/$b"
test "$(find "$release/roots/shard" -maxdepth 1 -type l | wc -l)" -eq 2
check_manifest "$b" "$out_crystal" crystal
printf 'Passed: publish, branch skip, failures, stale build, retry, and independent host retention.\n'
