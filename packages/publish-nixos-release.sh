set -euo pipefail
umask 007
started=$SECONDS

host=${1:-}
if (( $# > 3 )) || [[ ! $host =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
  echo 'Usage: publish-nixos-release HOST [RELEASE_DIR [CACHE_URL]]' >&2
  exit 2
fi
release=${2:-/var/lib/nixos-releases}
cache=${3:-https://deploy-cache.lab.keyruu.de}
manifest=$release/manifests/$host.json
roots=$release/roots/$host
revision=$(git rev-parse --verify HEAD)
root=$roots/$revision
mkdir -p -- "$roots"

main_tip() {
  git ls-remote --exit-code origin refs/heads/main | cut -f1
}

exec 9>>"$roots/.publish.lock"
flock 9
tip=$(main_tip)
if [[ $revision != "$tip" ]]; then
  echo "Skipping $revision: no longer the main tip"
  exit 0
fi

previous=
if [[ -f $manifest ]]; then
  previous=$(jq -er '.rev | select(test("^[0-9a-f]{40}$"))' "$manifest")
  if [[ $revision == "$previous" ]]; then
    test -L "$root"
    echo "Skipping $revision: already published"
    exit 0
  fi
  git merge-base --is-ancestor "$previous" "$revision"
fi

tmp=
cleanup() {
  if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi
  # Don't drop the new root if interrupted just after the atomic rename.
  if [[ ! -e $manifest ]] || { live=$(jq -er .rev "$manifest") && [[ $live != "$revision" ]]; }; then
    rm -f -- "$root"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

build_started=$SECONDS
printf 'Building %s (release checks took %ss)\n' "$host" "$((build_started - started))"
out=$(nix build --no-accept-flake-config --out-link "$root" --print-out-paths \
  ".?submodules=1#nixosConfigurations.$host.config.system.build.toplevel")
verify_started=$SECONDS
printf 'Built %s in %ss; verifying private cache\n' "$host" "$((verify_started - build_started))"
[[ $out =~ ^/nix/store/[0-9abcdfghijklmnpqrsvwxyz]{32}-nixos-system-$host-[^/[:space:]]+$ ]]
# Same system as the live release (e.g. an image bump on another host): keep
# the manifest, so Comin sees nothing new. The previous root keeps $out alive.
if [[ -n $previous ]] && [[ $(jq -r .store_path "$manifest") == "$out" ]]; then
  printf 'Skipping %s: %s unchanged since %s\n' "$revision" "$host" "$previous"
  exit 0
fi
test -x "$out/bin/switch-to-configuration"
nix-store --query --roots "$out" | grep -Fx -- "$root -> $out" >/dev/null
nix store verify --store "$cache" --no-contents --sigs-needed 1 \
  --option narinfo-cache-negative-ttl 0 "$out"
printf 'Verified %s in %ss\n' "$host" "$((SECONDS - verify_started))"

tmp=$(mktemp "$release/manifests/.$host.json.XXXXXX")
jq -n --arg host "$host" --arg rev "$revision" --arg path "$out" --arg time "$(date -u +%FT%TZ)" \
  '{version: 1, hostname: $host, rev: $rev, store_path: $path, updated_at: $time}' > "$tmp"
chmod 0644 "$tmp"
tip=$(main_tip)
if [[ $revision != "$tip" ]]; then
  echo "Skipping $revision: main advanced during the build"
  exit 0
fi
printf 'Publishing %s.json for %s\n' "$host" "$revision"
mv -fT -- "$tmp" "$manifest"
trap - EXIT
printf 'Published %s.json for %s: %s\n' "$host" "$revision" "$out"

for link in "$roots"/*; do
  name=${link##*/}
  if [[ -L $link && $name =~ ^[0-9a-f]{40}$ && $name != "$revision" && $name != "$previous" ]]; then
    rm -f -- "$link"
  fi
done
