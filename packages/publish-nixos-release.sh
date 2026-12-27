set -euo pipefail
umask 007

# Run from a checkout containing REVISION (nixbot's worktree), after nixbot
# built OUT_PATH; this only roots it and swaps the host's manifest.
host=${1:-} out=${2:-} revision=${3:-}
if (( $# < 3 || $# > 4 )) || [[ ! $host =~ ^[a-z0-9][a-z0-9-]*$ || ! $revision =~ ^[0-9a-f]{40}$ ]] ||
  [[ ! $out =~ ^/nix/store/[0-9abcdfghijklmnpqrsvwxyz]{32}-nixos-system-$host-[^/[:space:]]+$ ]]; then
  echo 'Usage: publish-nixos-release HOST OUT_PATH REVISION [RELEASE_DIR]' >&2
  exit 2
fi
release=${4:-/var/lib/nixos-releases}
manifest=$release/manifests/$host.json
roots=$release/roots/$host
root=$roots/$revision
mkdir -p -- "$roots"

exec 9>>"$roots/.publish.lock"
flock 9

previous=
if [[ -f $manifest ]]; then
  previous=$(jq -er '.rev | select(test("^[0-9a-f]{40}$"))' "$manifest")
  if [[ $revision == "$previous" ]]; then
    echo "Skipping $revision: already published"
    exit 0
  fi
  # Builds can finish out of order; never move a host backwards. After a
  # force-push the live revision is no ancestor of main (or gone from the
  # clone), so only an older revision is refused, not a diverged one.
  if git merge-base --is-ancestor "$revision" "$previous" 2>/dev/null; then
    echo "Skipping $revision: older than the live $previous"
    exit 0
  fi
  # Same system as the live release (e.g. an image bump on another host):
  # keep the manifest, so Comin sees nothing new.
  if [[ $(jq -r .store_path "$manifest") == "$out" ]]; then
    printf 'Skipping %s: %s unchanged since %s\n' "$revision" "$host" "$previous"
    exit 0
  fi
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

nix-store --realise --add-root "$root" "$out" >/dev/null
test -x "$out/bin/switch-to-configuration"

tmp=$(mktemp "$release/manifests/.$host.json.XXXXXX")
jq -n --arg host "$host" --arg rev "$revision" --arg path "$out" --arg time "$(date -u +%FT%TZ)" \
  '{version: 1, hostname: $host, rev: $rev, store_path: $path, updated_at: $time}' > "$tmp"
chmod 0644 "$tmp"
mv -fT -- "$tmp" "$manifest"
trap - EXIT
printf 'Published %s.json for %s: %s\n' "$host" "$revision" "$out"

for link in "$roots"/*; do
  name=${link##*/}
  if [[ -L $link && $name =~ ^[0-9a-f]{40}$ && $name != "$revision" && $name != "$previous" ]]; then
    rm -f -- "$link"
  fi
done
