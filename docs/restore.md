# Restore Immich to scratch on `glass`

**Restore two snapshots from one repository.** Leave production running. This
drill tests whether PostgreSQL can open the restored library and whether its
records match the original files. It does not replace live data or start a
second Immich server.

| Restic tag | Backed-up path | What to recover |
| --- | --- | --- |
| `immich` | `/etc/stacks/immich` | `pgdata`, the physical PostgreSQL cluster. The model cache is disposable. |
| `immich-photos` | `/main/immich` | The tree mounted at `/data`, including originals. |

The [stack backup](../modules/aspects/options/my/services.nix) stops all four
Immich units and starts them again afterwards. The [photo job](../modules/aspects/services/immich.nix)
runs separately, without those hooks. The two snapshots are **not atomic**.
Files referenced through `/usr/src/app/extra-main` outside `/main/immich`
need their own backups.

[![Restore the stack and photos from local Restic or B2, then compare an original with its database record.](https://shinyflakes.keyruu.de/restore.png)](https://shinyflakes.keyruu.de/#/view/restoreGuide/)

[Restic restore drill on the interactive map](https://shinyflakes.keyruu.de/#/view/restoreGuide/) · [LikeC4 source](likec4/restore.c4)

## 1. Choose one repository

Use one root Bash session on `glass` with [SOPS secrets](secrets.md) available.
Run the blocks one at a time and **stop on any error**. Keep output private:
filenames and database rows can identify people.

**Local:** start `sudo bash`. The [encrypted storage target](service-stacks.md#encrypted-storage-on-glass)
and the Restic server must already be active. The NixOS wrapper supplies the
repository and password files. Both tags are in the same repository.

```bash
systemctl is-active zfs-encrypted.target
systemctl is-active restic-rest-server.service
r() { restic-immich "$@"; }
```

**Backblaze B2 instead:** start `sudo nix shell nixpkgs#restic -c bash` for a
plain Restic binary. Let systemd load the [copy job's environment](../modules/aspects/server/backup.nix)
for each invocation. Don't print or source that file, or use the local wrapper.

```bash
r() {
  systemd-run --quiet --wait --pipe --collect \
    -p EnvironmentFile=/run/secrets/rendered/restic-b2.env \
    env -u RESTIC_FROM_REPOSITORY -u RESTIC_FROM_PASSWORD_FILE \
    "$(command -v restic)" "$@"
}
```

B2 gets a daily copy with separate retention. It can lag behind local backups,
and snapshot IDs can differ. If a copy is missing, check
`journalctl -u restic-copy-to-b2.service` rather than starting the copy job:
it also prunes snapshots.

## 2. Pick a pair before the incident

```bash
r snapshots --host glass --tag immich
r snapshots --host glass --tag immich-photos
```

Check the paths against the table. Pick IDs close together in the same
[backup window](../modules/aspects/options/backup.nix), both before any loss
or corruption. Don't use `latest`. If a tag is missing, check the corresponding
`restic-backups-immich.service` or `restic-backups-immich-photos.service` journal.
If you change repositories, list both tags again.

```bash
read -rp 'immich snapshot ID: ' stack
read -rp 'immich-photos snapshot ID: ' photos
r stats --mode restore-size "${stack:?}" "${photos:?}"
```

## 3. Restore into an empty directory

Use an encrypted, private scratch filesystem **outside `/main` and `/etc/stacks`**.
The live server mounts all of `/main`. Check the mount and leave room beyond
Restic's estimate for PostgreSQL writes. A full B2 restore downloads the library.

```bash
read -rp 'Absolute scratch mount point: ' base
findmnt --mountpoint "${base:?}"
df -h -- "$base"
```

```bash
umask 077
scratch=$(mktemp -d -- "${base:?}/immich-drill.XXXXXXXX")
printf 'Drill directory: %s\n' "${scratch:?}"
r restore "${stack:?}" --target "${scratch:?}/stack" --verify
r restore "${photos:?}" --target "${scratch:?}/photos" --verify
pg="$scratch/stack/etc/stacks/immich/pgdata"
media="$scratch/photos/main/immich"
stat -c '%u:%g %a %n' "$pg" "$media"
head -n 1 "$pg/PG_VERSION"
```

Both restores must finish without errors. `--verify` checks bytes against
Restic, not whether the two jobs captured the same library.

## 4. Start only the scratch database

Use the [PostgreSQL image](../modules/aspects/services/immich.nix) from the
revision that made the backup. The example expects major version `14`, owner
`999:999` and the image already present on `glass`. Stop if they differ. Don't
initialize an empty cluster, upgrade it, or mount live volumes. Starting
PostgreSQL writes to the scratch copy.

```bash
image=ghcr.io/immich-app/postgres:14-vectorchord0.3.0-pgvectors0.2.0
cid=$(podman run -d --pull=never --network=none --user 999:999 \
  -v "${pg:?}:/var/lib/postgresql/data" --entrypoint postgres "$image" \
  -D /var/lib/postgresql/data -k /tmp -c listen_addresses='')
podman exec "${cid:?}" pg_isready -h /tmp
```

Repeat `pg_isready` until it reports `accepting connections`. If startup fails,
inspect `podman logs "$cid"`. Use the role and database names for this backup,
not a password or a production connection URL. The socket is inside the container.

```bash
read -rp 'Database role: ' role
read -rp 'Immich database: ' db
podman exec -it "${cid:?}" psql -X -h /tmp -U "${role:?}" -d "${db:?}"
```

## 5. Match records to originals

In `psql`, inspect the schema first. For a release with `public.asset` and
`"originalPath"`, sample the newest and oldest uploads:
If names differ, use `\dt` and `\d` to find the original path and checksum.

```sql
\d public.asset
WITH originals AS (
  SELECT "createdAt", "originalPath", encode(checksum, 'hex') AS digest
  FROM public.asset WHERE "deletedAt" IS NULL
)
(SELECT * FROM originals ORDER BY "createdAt" DESC LIMIT 5)
UNION ALL
(SELECT * FROM originals ORDER BY "createdAt" ASC LIMIT 5);
\q
```

For an original under `/data`, strip that prefix: `/data/library/a.jpg` maps
to `library/a.jpg` below. Use only paths inside the restored media tree.
For Immich's 40-character SHA-1 digest, compare the first field with `digest`:

```bash
read -rp 'Original path relative to /data: ' relative
sha1sum -- "${media:?}/${relative:?}"
```

**Pass:** both restores verified, the offline database opened, and sampled old
and recent originals matched. This is a spot check, not proof of every asset.
On a missing file or mismatch, check the path mapping and backup times. Try
another pair in a fresh directory; don't promote a failed restore.

Clean up the disposable container even if a check failed. This leaves the
restored files in place.

```bash
podman stop "${cid:?}"
podman rm "${cid:?}"
printf 'Review scratch directory before removing it: %s\n' "${scratch:?}"
```

Record the repository, both IDs, timestamps and result privately. Remove only
the confirmed drill directory from scratch storage and exit the root shell.
