# Add or convert a Quadlet service

Start with a working service aspect: [Radicale](../modules/aspects/services/radicale.nix)
for a single container, or [Paperless](../modules/aspects/services/paperless.nix)
for an app with dependencies and secrets. For the available options, see the
[service registry](../modules/aspects/options/my/services.nix) and
[stack module](../modules/aspects/options/my/stack.nix).

## Set up the stack

1. **Map the existing service.** When converting from Compose, identify each
   image, volume, published port, environment variable, and dependency.
   Decide what data must be backed up and which containers need to talk.
2. **Define the service on its host.** Add a `den.aspects.services.<name>.nixos`
   aspect under `modules/aspects/services/` and include it on the target host.
   Set `services.my.<name>.stack.enable = true` and define the containers by
   short names. Use versioned image tags or digests and Quadlet's `exec` for
   arguments, not Compose's `command`.
3. **Wire networking and storage.** Set `services.my.<name>.port` to the host
   port. For a proxied service, publish `127.0.0.1:${toString my.port}:<containerPort>`
   and enable the desired proxy. Use `stack.directories` and mount from
   `${my.stack.path}` (defaults to `/etc/stacks/<name>`). `stack.user.enable`
   creates a system user and group; its directories default to `0750` with
   that ownership. Override `path`, `mode`, `owner`, or `group` per directory
   as needed. Use a stack bridge (`stack.network.enable`) only when containers
   need it, and add explicit network aliases as needed. Use direct Quadlet
   containers for host networking, as in
   [Home Assistant](../modules/aspects/services/home-assistant/home-assistant.nix).
4. **Wire dependencies and secrets.** Use `dependsOn = [ "db" ]` for siblings;
   the stack adds both `After` and `Requires`. For external dependencies use
   the units' `.ref` in `unitConfig`. Non-sensitive variables go in
   `environments`; render sensitive ones with [SOPS](secrets.md) and pass the
   template path in `environmentFiles`. Put `restartUnits` on the template
   and use the actual generated `.service` names.
5. **Verify before deployment.** Use `backup.enable = true` if the data needs
   backups, and override `backup.paths` if important data lives outside the
   stack directory. Inspect the generated units and build without switching.
   If the app supports it, set `containerConfig.healthCmd` and related
   Quadlet options (`healthInterval`, `healthTimeout`, `healthRetries`,
   `healthStartPeriod`, `healthOnFailure`), not a Compose healthcheck block.
   `dependsOn` only orders systemd units; don't assume the database is ready.

## Generated names and restarts

[![Quadlet generates systemd units. A SOPS template change restarts only the service that reads it.](https://shinyflakes.keyruu.de/immich.png)](https://shinyflakes.keyruu.de/#/view/immichGuide/)

[SOPS & Quadlet on the interactive map](https://shinyflakes.keyruu.de/#/view/immichGuide/)

- A single container keeps its key as the unit name: `radicale` →
  `radicale.service`. Name its key after the stack to avoid collisions.
  Multi-container stacks prefix each key: `paperless` + `broker` →
  `paperless-broker.service`. No `quadlet-` prefix. Adding a second container
  renames the first; update template restarts, dependent units, network
  references, and any explicit backup unit overrides.
- `backup.enable` uses the generated container units and defaults paths to
  `[ stack.path ]`. The module only backs up configured paths, not every
  volume mounted by Podman. The [Immich restore drill](restore.md) shows how
  to check a stack backup against a separate photo backup.
- For a **non-secret** config file, use `unitConfig.X-RestartTrigger` with the
  file's store path (see Radicale). For a config containing secrets, render
  it with SOPS at activation time and use template `restartUnits` instead.
  Quadlet already defaults to `Restart=always` in this repo.

## Hardening

Enable `stack.security.enable` for new stacks. Per-container `security.*`
settings override stack defaults (`null` inherits). Check the image entrypoint
before granting exceptions:

- A read-only root filesystem still allows writes to writable mounted volumes
  and tmpfs. Prefer mounting the required write paths to disabling read-only
  mode for the whole root filesystem.
- Entrypoints that start as root and drop privileges may need capabilities
  in `containerConfig.addCapabilities`. For example, official PostgreSQL
  images may need `CHOWN`, `FOWNER`, `DAC_OVERRIDE`, `SETUID`, and `SETGID`;
  Redis-style `su-exec` entrypoints may also need `SETPCAP`. Verify against the
  specific image. `noNewPrivileges` blocks privilege gains, not drops; don't
  disable it just because an entrypoint changes user.
- `security.memoryLimit` maps to Quadlet's memory limit. For a CPU limit,
  use `containerConfig.podmanArgs = [ "--cpus=0.5" ];`.

## Encrypted storage on glass

Set `services.my.<name>.zfs = true` if a stack uses encrypted ZFS data. It wires
`Requires` and `After` on `zfs-encrypted.target` and makes the target want the
container services. For non-stack services, set all three systemd relationships
(`requires`, `after`, `wantedBy`) to `zfs-encrypted.target` yourself. See
[`nas.nix`](../modules/hosts/glass/nas.nix) for the target and key check and
[`backup.nix`](../modules/aspects/server/backup.nix) for a non-stack example.

After boot, run `sudo zfs-unlock` on `glass`. It loads keys, mounts datasets,
and starts the target; gated services don't start until then.
