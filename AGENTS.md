# Shinyflakes instructions

`AGENTS.md` is the canonical repo guide; `CLAUDE.md` is a symlink to it. Read
[README.md](README.md) for the fleet overview and the
[`shinyflakes-den` skill](modules/aspects/agents/skills/shinyflakes-den/SKILL.md)
for Den's evaluation model and local examples.

## Where changes go

| Concern                                           | Location                                                                                               |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Machine registration, hardware, networking, disks | `modules/hosts/<host>/`; register in `default.nix`, split related config across sibling files          |
| Shared OS config and bundles                      | `modules/aspects/{core,workstation,server,roles}/`                                                     |
| User environment and apps                         | `modules/users/` and `modules/aspects/{tools,shell,editors,terminals,browsers}/`                       |
| Services and common options                       | `modules/aspects/services/`, `modules/aspects/options/`, and `modules/policies/`                       |
| Other outputs                                     | `modules/phone.nix` for Nix-on-Droid, `packages/` for custom packages, `terraform/` for infrastructure |

- `flake.nix` loads tack pins and uses flake-parts with import-tree over
  `modules/`. A discovered file defines config; a reusable aspect still
  needs to be included where it should apply. Files prefixed with `_` are
  skipped by discovery and can be imported explicitly, like
  `modules/hosts/crystal/_disk.nix`.
- Compose named aspects with `includes = [ den.aspects.category.name ];`.
  Use `imports` inside `nixos` or `homeManager` for ordinary class modules.
  Add a sibling file with the same aspect path when splitting a concern;
  class definitions merge through the Nix module system, not by file order.
- Keep host-specific settings on the host and shared behavior in a reusable
  aspect. Start with the narrowest include that fits. Use schema options for
  typed entity metadata, and class options for evaluated configuration.
  Use Den context arguments rather than passing entity data via `specialArgs`.
- `modules/den.nix` owns the shared state versions and hostname battery. Don't
  duplicate them per host or user. Use `inputs'` and `self'` for system-selected
  inputs and outputs, and scope unfree allowances to the aspect that needs them.

## Git, submodules, and pins

- Write plain commit messages and PR descriptions: no `Co-Authored-By`
  trailers or other agent attribution.
- Track new module files before evaluating; untracked files are not in Nix's
  Git source snapshot. Changes to tracked files need not be committed first.
- Initialize `modules/aspects/private/` and `modules/aspects/agents/`. Use
  `?submodules=1` in every reference to this flake. Add an empty public stub in
  `modules/aspects/placeholder.nix` when an aspect is only defined in a submodule.
  Stubs keep names resolvable; they do not supply private data or a full build.
- `.tack/pins.toml` defines dependency groups; `.tack/pins.lock.json` locks
  them. There is no root `flake.lock`. Use `tack look` to inspect drift and
  `tack update <pin-or-group>` for targeted updates. When needed, pass
  `GH_TOKEN=$(gh auth token)` to tack to avoid GitHub rate limits.
- Keep common follows in `[all_follow]`. Preserve intentional
  `exclude_follow = ["*"]` entries for pins that need their own dependencies,
  for example to match a binary cache. Use `tack add <name> gh:owner/repo` for a
  new GitHub pin, move it into the appropriate group, and review the lock diff.

## Services and secrets

- Declare a service once under `services.my.<name>` and include its aspect on
  the machine running it. The registry emits service facts from evaluated
  NixOS config; `modules/policies/services-collect.nix` collects them for
  consumers like Gatus, Prometheus, Caddy, and Pocket ID. Use the existing
  options for the integrations you want rather than adding duplicate entries
  on consumer hosts. Verify both sides when you change a collected fact.
- Publish proxied containers on loopback by default. To expose an Nginx-backed
  service through `shard`'s public Caddy, explicitly enable `proxy.public`
  with `proxy.server = "nginx"`. Services proxied directly by Caddy don't use
  `proxy.public`. Keep access restrictions in place when changing routes.
- Prefer the `stack` module. Use versioned image tags or digests and
  `dependsOn` with short sibling names. Multi-container stacks generate
  `<stack>-<short>.service`; single-container stacks keep the short name.
  Verify the generated name before referencing it in a SOPS restart or
  dependency. Use Quadlet health options and retain hardening unless the image
  requires a specific exception. See the [stack guide](docs/service-stacks.md).
- Keep secret values in [SOPS](docs/secrets.md), not in Nix store files. Use
  camelCase secret names, and put `restartUnits` on the SOPS template that
  consumes the secrets. Use `X-RestartTrigger` for non-secret store files.
  Keep personal data and service access grants in the private submodule's
  `den.people` definitions. For SSO, follow the [OIDC guide](docs/pocket-id-oidc.md).
- On `glass`, set `services.my.<name>.zfs = true` for stacks using encrypted
  datasets. Non-stack services must wire `zfs-encrypted.target` explicitly.
  [`zfs-unlock`](packages/zfs-unlock.nix) starts the target after unlocking
  and mounting the datasets. See the [storage notes](docs/service-stacks.md#encrypted-storage-on-glass).

## Verify without deploying

From the Shinyflakes root, start with the narrowest output that exercises the
change, then build the affected host if needed:

```sh
nix eval --json '.?submodules=1#nixosConfigurations' --apply builtins.attrNames
nix eval '.?submodules=1#nixosConfigurations.glass.config.services.my.karakeep.proxy.enable'
nixos-rebuild build --flake '.?submodules=1#crystal'
```

Use the flake output name, not necessarily the OS hostname. Never recursively
scan `/nix/store`; use `nix eval` or `nix path-info` to locate the specific store
path you need. Don't switch a running host as a verification step. For install
or deployment, see the [NixOS guide](docs/install-nixos.md); for phone setup,
see the [Nix-on-Droid guide](docs/install-nix-on-droid.md).
