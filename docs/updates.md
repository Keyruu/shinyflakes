# Automated dependency updates

[`shinyflakes-update`](../packages/shinyflakes-update/update.mts) keeps this
repo's dependencies current. It runs daily on `glass`
([aspect](../modules/aspects/services/shinyflakes-update.nix)), pushes one
branch per update group to the knot and opens a Tangled pull request for it.
nixbot builds each branch on push; merge the pull requests you want.

## Branch model

- Each group is regenerated from a fresh `origin/main` on every run and
  committed as `chore(deps): …` by `ci-bot` (ci-bot.keyruu.de).
- The branch is `update/<group>`, pushed with `--force-with-lease`. If its tree
  already matches the remote branch, nothing is pushed.
- When a group finds nothing to update (it landed, or upstream moved back),
  its branch is deleted. A full run also deletes branches whose group no longer
  exists. Branches with fixes that aren't on `main` are kept.
- Commit fixes on top of the update commit; don't amend it. After pushing one,
  run `tangled pull resubmit` to show it in the pull request. Every run puts them
  back on top of the regenerated update, also when it moves to a new version. If
  one no longer applies, the branch stays as it is and the run reports it:
  rebase the fix by hand, or drop it from the branch.
- An update that doesn't evaluate or build is still pushed, so it can be fixed
  on its branch. The pull request shows the error under "Needs fixes".
- A group that fails for another reason (resolution, a hash, the network)
  isn't pushed; the run continues with the next group and exits non-zero.

## Pull requests

- `[pulls]` in `updates.toml` names the repository and the bot account. The
  service logs `ci-bot.keyruu.de` in with an app password (SOPS
  `ciBotAppPassword`) and drives the `tangled` CLI from the `tangled` input.
- A pushed branch gets a new pull request, or a new version of its open one
  (`tangled pull resubmit`) with a refreshed title and body.
- The body records the branch's tree. If it doesn't match, for example because
  the last run failed halfway, the next run catches up. A pull request you close
  by hand stays closed until its branch changes.
- The body has a changelog, see [below](#changelogs). It is written when the
  branch changes, so an unchanged pull request keeps its text.
- Pruning a branch closes its open pull request first. Open pull requests whose
  branch is gone are closed too.
- The body's last line, ``shinyflakes-update branch: `update/<group>` ``, ties a
  pull request to its branch. Only pull requests by the bot account count.
- Labels show in the list what is ready. They are only for people: the tools
  never read them, create missing ones themselves, and log a failure to set one.

  | Label       | Set by         | Meaning                                                 |
  | ----------- | -------------- | ------------------------------------------------------- |
  | `needs-you` | agent          | Something has to be done before merging, see its comment |
  | `reviewed`  | agent          | Nothing to do before merging                            |
  | `broken`    | updater, agent | Evaluation or build fails                               |
  | `upstream`  | updater, agent | nixpkgs itself is broken; waits for a fix there         |
  | `major`     | updater        | New major version                                       |

  A new version starts without the old labels; regenerating the same one on a
  newer `main` keeps them. The agent only labels what it reviewed, so digests,
  revisions and pin groups have none unless something broke.
- A pull request failure is reported and makes the run exit non-zero, but
  never stops the branch updates. `--no-pulls` skips pull requests; `--dry-run`
  never touches them.

## Kinds

Update metadata lives next to each value as a `# update:` comment.
[`updates.toml`](../updates.toml) only holds global defaults: bot identity,
tack groups and follow-up commands, scanned paths, npm projects, and image
defaults.

| Kind         | Groups                                   | What happens                                                                                                                                                      |
| ------------ | ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tack`       | `tack-<group>` per `[inputs.<group>]`    | `tack update <group>`; optional follow-up commands (`pkgs` refreshes Caddy's hash).                                                                               |
| `source`     | `src-<owner-repo>`, `go-<owner-repo>`    | Bumps a value annotated with `# update:`, runs `update-hash`, then builds the package. Files sharing a dependency form one group.               |
| `nix-update` | `pkg-<name>`                             | `nix-update --flake [args] <name>` and a build for packages annotated `# update: nix-update [args]` above `version`.                                               |
| `npm`        | `npm-<package>`, `npm-<package>-major`   | Bumps the direct dependencies of a project in `[npm.projects]` and refreshes its lock file and `npmDepsHash`, then builds the package. New majors get their own branch; versions younger than `min_age_days` wait. |
| `image`      | `image-<repo>`, or `image-<group>`       | Newest tag of the same shape for literal `image = "repo:tag[@digest]"` strings; digest pins move to the new tag's index digest. Platforms may not shrink.          |

Groups listed in `[tack.hydra]` (`pkgs`) are checked for packages that nixpkgs
itself fails to build, since `glass` would have to compile them and probably fail
too. The updater dry-runs every host in `checks`, then looks up each derivation no
cache has: Hydra keeps a log for everything it built, so a log without a cached
output means the build failed. Add a regex to `ignore` to accept that, for example
for a flaky test.

The update is pushed anyway, but with `git push -o skip-ci`, so nixbot doesn't
build it. The pull request names the packages under "Broken in nixpkgs" and gets
the label `upstream`; don't merge it like that. The
[update agent](#broken-in-nixpkgs) looks for a fix. Once Hydra has the packages, or
a patch replaces them, the next run pushes the branch to CI.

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

Images with the same `group=` share one branch and pull request. If they are all
on the same tag now, they only move to a tag every one of them has:

```nix
# update: group=immich
image = "ghcr.io/immich-app/immich-server:v3.4.2";
# update: group=immich
image = "ghcr.io/immich-app/immich-machine-learning:v3.4.2";
```

`tag_regex` compares its numeric capture groups in order. Images matching the
global `disabled` list (databases that move with their data) are skipped
unless the comment says `enabled=true`. Image bumps only change the host that
runs the stack, so CI rebuilds and releases just that one.

## Changelogs

[`changelog.mts`](../packages/shinyflakes-update/changelog.mts) collects them.
A lookup that fails leaves only a link and never stops an update.

- Version bumps list the GitHub releases between both versions. Bumps to a
  revision, or without a matching release, list the commits instead.
- `git+https` pins are cloned without credentials to read their commits.
- Images name their repository in the `org.opencontainers.image.source` label.
  If it is missing or names a base image, set it above the image:

  ```nix
  # update: changelog=Sonarr/Sonarr
  image = "ghcr.io/hotio/sonarr:release-4.0.20.3014";
  ```

- `path=` on a `git-refs` annotation limits the commits to a monorepo folder,
  for example `path=extensions/karakeep`.
- nixpkgs has too many commits to list. Groups in `[tack.dix]` (`pkgs`) list the
  hosts' package changes instead, compared by
  [dix](https://github.com/manic-systems/dix). The hosts are evaluated but not
  built, so the second list also contains build-time dependencies.
- Long notes are shortened to fit Tangled's limit.

`--dry-run` prints the whole pull request body.

## Tests

```sh
node --test packages/shinyflakes-update/*.test.mts
```

## Update agent

[`agent.mts`](../packages/shinyflakes-update/agent.mts) runs hourly on `glass` as
`shinyflakes-update-agent`
([aspect](../modules/aspects/services/shinyflakes-update-agent.nix)), with its own
clone. The updater never waits for it. `[agent]` in `updates.toml` sets the model
and switches it off.

It looks at an update branch with an open pull request when

- the update is a new version of an image or package, once per version. Digests,
  revisions and pin groups have no release notes to check;
- a pin group causes evaluation errors or warnings that `main` doesn't have;
- nixpkgs fails to build a package our hosts need, see [below](#broken-in-nixpkgs);
- nixbot failed to build the branch. Interrupted builds, network errors and
  secrets missing from `secrets.yaml` don't count; only a person can add those.

The agent (pi) reads the changelog and migration guides, edits the
configuration and reports. The runner evaluates every host and builds the changed
packages; if that finds problems the agent gets them back, for three rounds at
most. If all is well, the edits are pushed as a commit on top of the update.
Either way it comments on the pull request: what changed, what to do by hand, or
what still fails. If someone has to act before the merge, the headline says so.
Backups don't count, they run daily. It must not weaken security to get a build
passing. It never merges, and nothing is started, so a green evaluation doesn't
prove that a service works.

Changelogs are untrusted text. pi therefore runs in a bubblewrap jail with a copy
of the public repository and nixpkgs, without a shell, Nix, the private submodules
or any credentials but its own API key and the scopeless `ciGithubToken`, which
only goes to `api.github.com`. It can only fetch public https pages. The
runner refuses edits outside `modules/`, `packages/` and `docs/`, and to CI, the
updater and the agent itself.

### Broken in nixpkgs

For these updates the agent gets the Hydra log and the recent nixpkgs
pull requests that name the package. It reports the ones that fix the build, and
the runner applies them with `tack patch add`, one commit each. It only takes pull
requests that are merged, or that a nixpkgs member wrote or approved at their last
commit, since anyone can open one. nixbot then builds the patched package, which can
take hours on `glass`; if that fails, the agent gets the log.

Without a usable pull request it comments what it found and waits. It looks again
when nixpkgs moves, or when another pull request naming the package appears or is
merged.

The updater applies the patch again whenever it regenerates the branch. It drops it
when Hydra builds the package without it, or when the pull request changed since it
was checked. After the merge, `tack update` drops it once nixpkgs contains it.

Its state is in `/var/lib/shinyflakes-update-agent/state.json`; delete a branch's
entry to have it reviewed again. To try it without pushing or commenting:

```sh
OPENCODE_API_KEY=$(sops decrypt --extract '["opencodeGoKey"]' secrets.yaml) \
  nix run '.?submodules=1#shinyflakes-update-agent' -- \
  --repo "$TMPDIR/su" --dry-run --only image-immich
```

`--only` reviews the group even if it was reviewed before.

## Run it locally

Use a dedicated clone: the tool resets its checkout for every group.

```sh
git clone ~/shinyflakes "$TMPDIR/su" && cd "$TMPDIR/su"
nix run ~/shinyflakes'?submodules=1#shinyflakes-update' -- --list
nix run ~/shinyflakes'?submodules=1#shinyflakes-update' -- --dry-run --only 'image-hotio-*'
```

`--only` takes group names or globs, `--kind` a kind; `--dry-run` commits
locally and prints the diffstat and pull request body without pushing, pruning or touching pull
requests. A real local run opens pull requests as whoever `tangled` is logged
in as; pass `--no-pulls` to avoid that. Set `GITHUB_TOKEN`
to avoid GitHub API rate limits.

## On glass

The service clones `ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes`
into `/var/lib/shinyflakes-update/repo`. The submodules use relative URLs, so
they come from the same knot. Its SSH host key is pinned in
[`knot.nix`](../modules/aspects/services/tangled/knot.nix). Secrets:

- `ciBotKnotKey`: SSH private key of the `ci-bot.keyruu.de` Tangled account,
  shared with nixbot. The bot needs push on `shinyflakes` and read on
  `privateflakes`; grant both on each repo's Access page in the knot UI
  (`https://knot.keyruu.de/#/a/<repo-did>`).
- `ciGithubToken`: GitHub token without scopes, for rate limits.
- `updaterDockerPassword`: Docker Hub password or token of `keyruu`, for rate
  limits. Without a working login the updater reads Docker Hub anonymously.
- `opencodeGoKey`: OpenCode Go API key of the update agent.

Run it now with `sudo systemctl start shinyflakes-update` and follow
`journalctl -u shinyflakes-update -f`.
