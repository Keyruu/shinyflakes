# Automated dependency updates

[`shinyflakes-update`](../packages/shinyflakes-update/update.py) replaces
Renovate for this repo. It runs daily on `glass`
([aspect](../modules/aspects/services/shinyflakes-update.nix)) and pushes one
branch per update group to the knot. Open or merge a PR from a branch you want;
CI builds it on push. Renovate keeps running during the transition.

## Branch model

- Each group is regenerated from a fresh `origin/main` on every run and
  committed as `chore(deps): …` by `ci-bot` (ci-bot.keyruu.de).
- The branch is `update/<group>`, pushed with `--force-with-lease`. If its tree
  already matches the remote branch, nothing is pushed.
- When a group finds nothing to update (it landed, or upstream moved back),
  its branch is deleted, but only if the last commit there is the bot's.
- Don't commit fixes onto a bot branch: the next changed update overwrites it.
  Put fixes on `main` or a branch of your own.
- A failing group (resolution, `update-hash`, build) isn't pushed; the run
  continues with the next group and exits non-zero.

## Kinds

Update metadata lives next to each value as a `# update:` comment.
[`updates.toml`](../updates.toml) only holds global defaults: bot identity,
tack groups and follow-up commands, scanned paths, and image defaults.

| Kind         | Groups                                   | What happens                                                                                                                                                      |
| ------------ | ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tack`       | `tack-<group>` per `[inputs.<group>]`    | `tack update <group>`; optional follow-up commands (`pkgs` refreshes Caddy's hash).                                                                               |
| `source`     | `src-<owner-repo>`, `go-<owner-repo>`    | Bumps a value annotated with `# update:` (or `# renovate:`), runs `update-hash`, then builds the package. Files sharing a dependency form one group.               |
| `nix-update` | `pkg-<name>`                             | `nix-update --flake --build [args] <name>` for packages annotated `# update: nix-update [args]` above `version`.                                                 |
| `image`      | `image-<repo>` per repository            | Newest tag of the same shape for literal `image = "repo:tag[@digest]"` strings; digest pins move to the new tag's index digest. Platforms may not shrink.          |

Annotations go on the line directly above the value:

```nix
# update: datasource=github-releases depName=9p4/jellyfin-plugin-sso
version = "v4.0.0.4";
# update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
rev = "7705eb9…";
# update: datasource=go depName=github.com/greenpau/caddy-security
caddySecurityVersion = "v1.7.0";
```

For nix-update, annotate the version line; anything after `nix-update` is
passed through:

```nix
# update: nix-update
version = "2.1.2";
# update: nix-update --version=branch
version = "0-unstable-2026-12-01";
```

Image tags only move to tags with the same prefix, suffix and number of
components, so `v1.2.3` won't jump to `v1.3.0-rc1` or `1.3.0-alpine`. Majors
are allowed by default; every branch is reviewed anyway. Override per image
with a comment directly above the `image =` line (quote values containing
backslashes):

```nix
# update: tag_regex='^release-(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?$'
image = "ghcr.io/hotio/sonarr:release-4.0.20.3014";
# update: allow_major=false
# update: platforms=linux/amd64,linux/arm64
image = "docker.io/eclipse-mosquitto:2.0.23";
```

`tag_regex` compares its numeric capture groups in order. Images matching the
global `disabled` list (databases that move with their data) are skipped
unless the comment says `enabled=true`. Image bumps only change the host that
runs the stack, so CI rebuilds and releases just that one.

## Run it locally

Use a dedicated clone: the tool resets its checkout for every group.

```sh
git clone ~/shinyflakes "$TMPDIR/su" && cd "$TMPDIR/su"
nix run ~/shinyflakes'?submodules=1#shinyflakes-update' -- --list
nix run ~/shinyflakes'?submodules=1#shinyflakes-update' -- --dry-run --only 'image-hotio-*'
```

`--only` takes group names or globs, `--kind` a kind; `--dry-run` commits
locally and prints the diffstat without pushing or pruning. Set `GITHUB_TOKEN`
to avoid GitHub API rate limits.

## On glass

The service clones `ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes`
into `/var/lib/shinyflakes-update/repo`. The submodules use relative URLs, so
they come from the same knot. The knot runs on glass, so the service pins its
host key: a root `ExecStartPre` derives `known_hosts` from the knot's own host
key file. Secrets:

- `ciBotKnotKey`: SSH private key of the `ci-bot.keyruu.de` Tangled account,
  shared with nixbot. The bot needs push on `shinyflakes` and read on
  `privateflakes`; grant both on each repo's Access page in the knot UI
  (`https://knot.keyruu.de/#/a/<repo-did>`).
- `ciGithubToken`: GitHub token without scopes, for rate limits.

Renovate is paused on glass while this updater runs (`modules/hosts/glass/default.nix`).

Run it now with `sudo systemctl start shinyflakes-update` and follow
`journalctl -u shinyflakes-update -f`.
