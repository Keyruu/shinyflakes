{ den, ... }: {
  den.aspects.workstation.default = {
    includes = with den.aspects.workstation; [
      appimage
      bluetooth
      build-machines
      den.aspects.core.comin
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
      services.comin = {
        fetcher.manifest.cacheUrl = "https://deploy-cache.lab.keyruu.de:7443";
        deployConfirmer.mode = "manual";
        desktop.enable = true;
      };
      # The desktop client exits when a deployment restarts the Comin daemon.
      systemd.user.services.comin-desktop = {
        partOf = [ "graphical-session.target" ];
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
      services.tailscale.extraSetFlags = [ "--operator=${user.userName}" ];
    };
  };
}
