<img src="assets/shinyflakes-crystal.png" alt="Shinyflakes logo" width="200" />

# ✨ shinyflakes ❄️

My personal Nix setup for a homelab, a VPS, Linux workstations, and an Android
terminal. Because if it's not in Git, did it even happen?

[Machines](#machines) · [Framework](#framework) ·
[Build and deploy](#build-and-deploy) · [Nix-on-Droid](#nix-on-droid)

## Machines

<p align="right">
  <a href="https://shinyflakes.keyruu.de/#/view/index/"><img alt="Explore interactive map" src="https://shieldcn.dev/badge/Explore_interactive_map_%E2%86%97.svg?variant=branded&amp;logo=nixos&amp;size=sm&amp;mode=light" /></a>
</p>

[![Shinyflakes fleet: Cloudflare fronts shard, which connects to glass over WireGuard. Glass backs up to Backblaze B2.](https://shinyflakes.keyruu.de/fleet.png)](https://shinyflakes.keyruu.de/#/view/index/)

| Flake output                        | What it does                                                                                                                   |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| [`glass`](modules/hosts/glass/)     | Home server and ZFS NAS. Runs Immich, Forgejo, Copyparty, Home Assistant, Jellyfin, Navidrome, the *arr stack, and monitoring. |
| [`shard`](modules/hosts/shard/)     | Hetzner VPS and public edge. Runs Caddy with Coraza and CrowdSec, Pocket ID for SSO, and Headscale.                            |
| [`thopter`](modules/hosts/thopter/) | ThinkPad X1 Yoga Gen 7, that I should sell.                                                                                    |
| [`powder`](modules/hosts/powder/)   | Work laptop and the phone terminal's SSH target.                                                                               |
| [`crystal`](modules/hosts/crystal/) | Framework laptop.                                                                                                              |
| [`blow`](modules/hosts/blow/)       | AMD desktop for gaming.                                                                                                        |

The NixOS hosts are `x86_64-linux`. My workstations share Niri, Dux Shell,
and Home Manager config. The names are a nod to the repo name.

## Framework

[`flake.nix`](flake.nix) loads dependency pins from
[tack](https://github.com/manic-systems/tack) and passes the modules discovered
by [import-tree](https://github.com/denful/import-tree) to
[flake-parts](https://github.com/hercules-ci/flake-parts).
[Den](https://github.com/denful/den) composes those modules into hosts and users.
A Den _aspect_ groups a concern across NixOS and Home Manager. Hosts and users
include the aspects they need instead of keeping copies of the same config.

| Where                                                                                   | What's there                                                             |
| --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------ |
| [`modules/hosts/`](modules/hosts/) and [`modules/users/`](modules/users/)               | Machine-specific config and the shared user environment.                 |
| [`modules/aspects/`](modules/aspects/)                                                  | Reusable roles, desktop config, and self-hosted services.                |
| [`packages/`](packages/) and [`terraform/`](terraform/)                                 | Custom Nix packages and Terranix definitions for Hetzner and Cloudflare. |
| [`.tack/pins.toml`](.tack/pins.toml) and [`.tack/pins.lock.json`](.tack/pins.lock.json) | Declared inputs and their locked revisions. No root `flake.lock`.        |

### Why Quadlet?

I can pin each app's container image independently of nixpkgs and still
treat it like a systemd service. With Podman
[Quadlet](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html)
and [quadlet-nix](https://github.com/SEIAROTg/quadlet-nix), I can check the
logs, resource usage, or health of one container and restart it without
bouncing the whole stack. I wrote more about it in my
[Quadlet post](https://keyruu.de/posts/quadlet/).

- The [`services.my` registry](modules/aspects/options/my/services.nix) ties
  services into proxies, monitoring, and OIDC. The
  [stack module](modules/aspects/options/my/stack.nix) handles common Quadlet
  plumbing such as data directories, networks, and backup wiring.
- [Tailscale clients](docs/install-nixos.md#join-the-private-tailnet) reach
  internal services through `glass`. On `powder`, Tailmux handles private
  access alongside the official work client. Only `glass` and `shard` use
  the separate WireGuard link for server traffic, including Caddy upstreams.
- [`secrets.yaml`](secrets.yaml) is encrypted with age via
  [sops-nix](https://github.com/Mic92/sops-nix). For container secrets I use
  SOPS templates with `restartUnits`; see the
  [Forgejo aspect](modules/aspects/services/forgejo.nix) for an example.
- On `glass`, encrypted ZFS datasets stay locked at boot. `sudo zfs-unlock`
  mounts them and starts the services that depend on them. Restic copies
  snapshots to Backblaze B2.

## Build and deploy

From the repo root, with flakes enabled and both submodules checked out:

```sh
# List the NixOS flake outputs.
nix eval --json '.?submodules=1#nixosConfigurations' --apply builtins.attrNames

# Build without activating. Use the flake output name, not the OS hostname.
nixos-rebuild build --flake '.?submodules=1#powder'
```

A full build needs access to the private submodule in
[`.gitmodules`](.gitmodules). Keep `?submodules=1` in local flake references
so Nix includes the submodules in its source snapshot. [Comin](https://github.com/nlewo/comin)
switches each host to its signed CI release. Servers use the WireGuard mesh;
[workstations](docs/install-nixos.md#workstation-updates) use the private tailnet.

Step-by-step guides:

- [Install or update a NixOS host](docs/install-nixos.md)
- [Provision and use SOPS secrets](docs/secrets.md)
- [Set up Secure Boot and optional TPM unlock](docs/secure-boot.md)
- [Automated dependency updates](docs/updates.md)

**Editing the repo:** start with [`AGENTS.md`](AGENTS.md) for Den conventions.
Add new module files to Git before evaluating so Nix can see them. To bump
inputs, use `tack update` for all pins or `tack update <pin-or-group>` for a
smaller update, then review the lock diff.

## Nix-on-Droid

The phone is a pocket terminal for my workstation.
[`modules/phone.nix`](modules/phone.nix) exposes
`nixOnDroidConfigurations.default` for `aarch64-linux`. It sets up Fish,
Starship, zoxide, SSH, a Mosh client, and a terminal key row for navigating
remote Zellij sessions.

See the [Nix-on-Droid setup guide](docs/install-nix-on-droid.md) for the
first switch, shared-storage Git permissions, and connecting to `powder`.

## Name and thanks

_Shinyflakes_ is a nod to the German documentary and a ~~terrible~~ Nix pun.
Steal ideas, patterns, or entire modules; just check component licenses and
don't run someone else's Disko config on your only drive.

Thanks to [@SEIAROTg](https://github.com/SEIAROTg) for quadlet-nix,
[@joinemm](https://github.com/joinemm) for getting me into NixOS
and the Munich NixOS meetup for teaching me the rest.
