{ den, ... }: {
  den.aspects.workstation.default = {
    includes = with den.aspects.workstation; [
      appimage
      bluetooth
      build-machines
      disk
      gotify-desktop
      kanata
      networking
      nix-ld
      onepassword
      plymouth
      printing
      secrets
      ssh
      sound
      sunshine
      systemd-boot
      udev
      wm
    ];

    homeManager.services.tailscale-systray.enable = true;

    nixos = { pkgs, user, ... }: {
      boot.kernelPackages = pkgs.linuxPackages_zen;
      services.tailscale.extraSetFlags = [ "--operator=${user.userName}" ];
    };
  };
}
