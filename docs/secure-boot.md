# Secure Boot and TPM unlock

The [Secure Boot aspect](../modules/aspects/workstation/secure-boot.nix)
configures Lanzaboote, installs `sbctl`, and uses `/var/lib/sbctl` for the
signing keys. Enable it by including `den.aspects.workstation.secure-boot`
in your host's `includes`.

## Enable Secure Boot

1. **Generate signing keys on the installed system.** Boot with Secure Boot
   off. If `sbctl` isn't installed yet, enter `nix shell nixpkgs#sbctl` and
   run `sudo "$(command -v sbctl)" create-keys`. Back up `/var/lib/sbctl`
   securely; the private keys there are needed to sign future generations.
2. **Build a signed generation.** Enable the aspect and run
   `sudo nixos-rebuild switch --flake '.?submodules=1#hostname'` from the
   checkout. Run `sudo sbctl verify` and confirm the current boot artifacts
   are signed before changing firmware settings.
3. **Enter Setup Mode in UEFI.** Follow the
   [Lanzaboote firmware instructions](https://github.com/nix-community/lanzaboote/blob/v1.1.0/docs/getting-started/enable-secure-boot.md)
   for your hardware. Don't use a blanket **Clear All Keys** option; it can
   erase the firmware's revocation database.
4. **Enroll the keys.** Back in NixOS, check Setup Mode with `sudo sbctl status`.
   Run `sudo sbctl enroll-keys --microsoft` to include Microsoft certificates
   used by some firmware and peripherals. Some models, including Framework
   laptops, may also need `--firmware-builtin`; check the firmware guide first.
5. **Verify after reboot.** If the firmware hasn't already enabled Secure
   Boot, enable it there. Boot NixOS and check `sudo sbctl status` or
   `bootctl status`.

## Optional: unlock LUKS2 with TPM2

This is separate from Secure Boot. Keep a working LUKS passphrase or recovery
key. Firmware or boot changes can change the measurements and make the TPM
refuse to unlock the disk.

1. Verify TPM2 is available (`systemd-cryptenroll --tpm2-device=list`), then
   identify your LUKS2 partition with `lsblk -f`. Make sure the NixOS initrd
   uses systemd and the LUKS entry's `crypttabExtraOpts` includes
   `"tpm2-device=auto"`.
2. With Secure Boot enabled, enroll a TPM slot. Replace the example device
   with the actual LUKS partition, not the decrypted `/dev/mapper` device.
   These PCRs cover firmware (0), firmware extensions and option ROMs (2),
   Secure Boot policy (7), and boot parameters measured by systemd-stub (12).

   ```sh
   sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=0+2+7+12 \
     /dev/disk/by-id/<your-luks-partition>
   ```

3. Reboot and check that unlocking works with the recovery passphrase handy.
   If platform measurements change, use the passphrase to boot and review
   the TPM enrollment. Do not remove your fallback passphrase slot.
