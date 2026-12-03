# Hetzner volume holding the nix store. The root LV (37G, disko-managed in
# aspects/server/hetzner/disk-root.nix) fills up during comin updates: two
# nixpkgs closures plus container images do not fit, and nix then GCs on every
# invocation, deleting comin's not-yet-built .drv.
#
# The volume is addressed by filesystem label and is created by hand, not by
# disko, so a disko run never reformats it.
{ ... }:
{
  den.aspects.prime.nixos = {
    fileSystems."/nix" = {
      device = "/dev/disk/by-label/nixstore";
      fsType = "ext4";
      # Every unit and the nix daemon read /nix; a missing volume must fail the
      # boot loudly instead of booting onto an empty store.
      neededForBoot = true;
    };
  };
}
