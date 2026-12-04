# Install and update a NixOS host

This assumes a UEFI machine, a NixOS installer USB, and access to both
[Git submodules](../.gitmodules). Replace `hostname` in the commands with the
NixOS flake output name, which may be different from the system hostname.

## Install on new hardware

1. **Boot the installer and connect to the network.** Plug in Ethernet or
   use `iwctl` on the minimal ISO: run `device list`, then `station <device>
scan`, `station <device> get-networks`, and `station <device> connect <SSID>`.
   Check network access before cloning.

2. **Clone the repo and define the host.** From a writable shell:

   ```sh
   git clone --recurse-submodules https://git.keyruu.de/lucas/shinyflakes.git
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

### Renaming a Comin-managed host

1. Publish any required submodule commits before updating their pointers in
   the parent repo. Prepare the new DNS records and SOPS entries, then build
   the new flake output without activating it. Keep the existing SSH, age,
   and WireGuard keys unless you intend to rotate them separately.
2. Use an existing SSH address or console to manually switch the host to the
   new output. Comin is still looking up the old hostname until the first
   successful switch; don't wait for it to deploy the rename itself.
3. Check access by the new hostname and confirm Comin looks up that output
   before retiring any temporary DNS aliases or fallback access.
