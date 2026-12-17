{
  den,
  ...
}:
{
  # Lucas desktop workstation. AMD, linuxPackages_zen, gaming.
  # Second den-native workstation after carryall.
  den.hosts.x86_64-linux.blow = {
    users.lucas = { };

    # Desktop: home is the always-on work display, side panel is the
    # secondary that handles social when docked.
    displays = {
      primary = [ "home" ];
      secondaries = [ "side" ];
      positions = {
        home = "0,0";
        side = "2560,720";
      };
    };
  };

  den.aspects.blow = {
    includes = [
      den.aspects.workstation.tailnet-client
      den.aspects.workstation.gaming
    ];

    nixos = {
      nixpkgs.hostPlatform = "x86_64-linux";

      fileSystems."/mnt/nvme-2tb" = {
        device = "/dev/disk/by-partuuid/082c5ca9-7153-4d1a-af2b-da0cbcc4e126";
        fsType = "btrfs";
        options = [
          "noatime"
          "compress=zstd"
        ];
      };

      networking.nftables.enable = true;

      services.libinput.enable = true;

      # Host-level extras on top of den.batteries.define-user.
      users.users.lucas.extraGroups = [
        "networkmanager"
        "ydotool"
        "disk"
      ];

      # Custom firewall ports for game servers (hytale UDP range, etc).
      networking.firewall.interfaces = {
        enp42s0 = {
          allowedTCPPorts = [
            6767
            8080
          ];
          allowedUDPPorts = [ 2021 ];
        };
      };

      documentation = {
        enable = true;
        doc.enable = false;
        man.enable = true;
        dev.enable = false;
        info.enable = false;
        nixos.enable = false;
      };
    };
  };
}
