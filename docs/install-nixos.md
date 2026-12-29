# Install and update a NixOS host

This assumes a UEFI machine, a NixOS installer USB, and access to both
[Git submodules](../.gitmodules). Replace `hostname` in the commands with the
NixOS flake output name, which may be different from the system hostname.

## Install on new hardware

1. **Boot the installer and connect to the network.** Plug in Ethernet or
   use `iwctl` on the minimal ISO: run `device list`, then `station <device>
scan`, `station <device> get-networks`, and `station <device> connect <SSID>`.
   Check network access before cloning.

2. **Clone the repo and define the host.** The private submodule needs an SSH
   key with access to the knot, and `knot.lab.keyruu.de` is only reachable from
   the LAN. From a writable shell:

   ```sh
   git clone --recurse-submodules ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes
   cd shinyflakes
   sudo nixos-generate-config --show-hardware-config --no-filesystems
   ```

   Use the generated hardware settings (or a hardware report like
   [`crystal` uses](../modules/hosts/crystal/default.nix)) when defining the
   new host under `modules/hosts/`. See [the Den conventions](../AGENTS.md).
   Keep filesystem definitions in the host's Disko config if Disko manages
   them. Make sure Git tracks the new files before running Nix. If the host
   needs secrets at activation, [provision its age identity](secrets.md)
   before installing. For a fresh Secure Boot setup, install without the
   Lanzaboote aspect first and [enable it after booting](secure-boot.md).

3. **Identify the disk and mount the target.** Compare `lsblk -o
NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS` with `ls -l /dev/disk/by-id/`
   and update the host's Disko layout. Use a stable `/dev/disk/by-id/` path
   when available. Skip formatting and mount manually if reusing a layout
   that must keep its data.

   **Destructive:** the script below wipes the disks named by the selected
   host's Disko config. Back up your data and verify the device IDs and host
   output before running it. Do not bypass Disko's confirmation.

   ```sh
   disko_script=$(nix build --no-link --print-out-paths \
     '.?submodules=1#nixosConfigurations.hostname.config.system.build.destroyFormatMount') &&
     sudo "$disko_script/bin/disko-destroy-format-mount"
   ```

   Verify the target mounts with `findmnt -R /mnt`, including the EFI mount
   if the host uses one.

4. **Install onto `/mnt`.** For hosts that require a secret to activate, make
   sure its private age identity is already at the configured path on the
   mounted target. From the checkout, run:

   ```sh
   sudo nixos-install --root /mnt --flake '.?submodules=1#hostname'
   ```

   Keep a checkout with both submodules on the installed system for later
   rebuilds. If the config doesn't already provide your user's password,
   run `sudo nixos-enter --root /mnt` and set it with `passwd <user>` before
   leaving the chroot.

5. **Reboot.** Run `sudo umount -R /mnt` and `sudo reboot`, then remove the
   installer USB. Verify you can log in before setting up Secure Boot or
   optional TPM unlocking.

## Update an existing system

Run these from the checkout. `build` doesn't activate anything. `test`
activates the configuration without changing the boot default. Use `switch`
when you want to both activate it and make it the boot default.

```sh
nixos-rebuild build --flake '.?submodules=1#hostname'
sudo nixos-rebuild test --flake '.?submodules=1#hostname'
sudo nixos-rebuild switch --flake '.?submodules=1#hostname'
```

### Seed the Powder CI build

Before the first push and whenever the [Aikido installer](../modules/hosts/powder/_aikido.nix)
hash changes, copy the pinned file from Powder to Glass. If it isn't already
in Powder's store, download `EndpointProtection-amd64.deb` from the dashboard
and run `nix-store --add-fixed sha256 EndpointProtection-amd64.deb` first.

Run from the checkout on Powder (Bash):

```bash
glass=root@192.168.100.7
deb=$(nix eval --raw '.?submodules=1#nixosConfigurations.powder.config.environment.systemPackages' \
  --apply 'ps: (builtins.head (builtins.filter (p: p.pname or null == "aikido-endpoint-protection") ps)).src.outPath') &&
  nix copy --to "ssh://$glass" "$deb" &&
  ssh "$glass" "nix-store --realise --add-root /var/lib/powder-aikido-installer '$deb'"
```

The root protects the installer from daily garbage collection. Glass's host
runner and private cache can read it. Keep the enrollment token on Powder.
Only the patched kernel image and modules are [allowlisted](../modules/aspects/server/package-cache-export.nix)
from Powder for the public cache.

### Join the private tailnet

1. On `blow`, `crystal` and `thopter`, Tailscale starts with
   `https://headscale.peeraten.net` as its login server. Run `tailnet-login`
   after activation and sign in through the browser. Tailscale accepts the
   home route and Blocky DNS.
2. On `powder`, keep the official Tailscale client signed in to Dash0.
   Open the private login URL from `sudo journalctl -u tailmux -b` in your
   browser. Tailmux stores the login under `/var/lib/tailmux`. It runs in
   TUN-only mode, so use the journal rather than `tailmux status`.
3. Off the home LAN, check `getent hosts nas.home` and open an authorized
   private service. On `powder`, also check a Dash0 host. Use full private
   names like `shard.cove.peeraten.net`, not raw tailnet IPs: the official
   client owns the work address range. See [phone SSH](install-nix-on-droid.md).
4. **For the cutover**, verify client logins and home access before deploying
   the server changes that retire the old peers. Keep independent console
   access. Publish the private submodule change before its parent pointer.
   Afterward, `sudo wg show mesh0 allowed-ips` must show only `10.67.0.2/32`
   on `shard` and `10.67.0.1/32` on `glass`. Check the public proxy and
   phone SSH before removing unused encrypted client keys.

### Workstation updates

Comin checks for a signed `main` release once a minute using the flake name
(`powder`, not the work hostname). Workstations download automatically but
**wait for approval** before switching. Servers still switch automatically.

Choose **Install now** to switch to the revision shown. Clicking the notification
body can also install it. Choose **Dismiss** to leave that release pending;
newer releases wait behind it. A reboot reminder on the prompt refers to the
current system, not the pending update.

To show the prompt again, run `systemctl --user restart comin-desktop`.
To approve from a terminal, check `comin status` and `comin confirmation show`,
then run `comin confirmation accept`.

1. For the first rollout, wait for Shard's Headscale policy and Glass's HTTPS
   cache to be live. Join the private tailnet with the owner's account.
2. [Switch once](#update-an-existing-system) to install Comin and, on Powder,
   the Tailmux domain pin. Check the release using the workstation's flake name:

   ```sh
   getent ahostsv4 deploy-cache.lab.keyruu.de
   curl -fsS https://deploy-cache.lab.keyruu.de:7443/releases/powder.json
   comin status
   systemctl --user status comin-desktop
   ```

   Expect Glass's tailnet address (a synthetic `198.18.0.0/15` address on
   Powder), not its LAN address. Blocky follows `glass.cove.peeraten.net`
   through MagicDNS. CI and the servers still use the mesh on port 443.
3. Use `comin suspend` before testing local changes and `comin resume` when
   ready to follow CI again. Suspending does not interrupt an active switch.

### Renaming a Comin-managed host

1. Publish any required submodule commits before updating their pointers in
   the parent repo. Prepare the new DNS records and SOPS entries, then build
   the new flake output without activating it. Keep the existing SSH, age,
   and WireGuard keys unless you intend to rotate them separately.
2. Use an existing SSH address or console to manually switch the host to the
   new output. Comin is still looking up the old flake name until the first
   successful switch; don't wait for it to deploy the rename itself.
3. Check access by the new hostname and confirm Comin looks up that output
   before retiring any temporary DNS aliases or fallback access.
