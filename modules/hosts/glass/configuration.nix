{ ... }:
{
  den.aspects.glass.nixos =
    {
      pkgs,
      lib,
      modulesPath,
      ...
    }:
    {
      imports = [
        (modulesPath + "/installer/scan/not-detected.nix")
      ];

      boot = {
        loader = {
          grub = {
            enable = true;
            efiSupport = true;
            efiInstallAsRemovable = true;
          };
        };
        # use predictable network interface names (eth0)
        kernelParams = [ "net.ifnames=0" ];
      };

      boot.kernelPackages = pkgs.linuxPackages_6_18;

      # glass is the build machine + harmonia cache: root the zellij fork and its
      # crane deps so daily nix-gc doesn't force a full ~14min rebuild
      system.extraDependencies = [
        pkgs.zellij
        pkgs.zellij.cargoArtifacts
      ];

      # Keep parallel compiles from starving services on the shared build host.
      nix.settings = {
        max-jobs = lib.mkForce 1;
        cores = 4;
      };

      networking.nftables.enable = true;

      services.resolved.enable = false;

      services.monitoring = {
        metrics = {
          enable = true;
          interface = "eth0";
        };
        logs = {
          enable = true;
          instance = "127.0.0.1";
          lokiAddress = "http://127.0.0.1:3030";
        };
      };

      hardware.cpu.amd.ryzen-smu.enable = true;

      users.groups.smtp.members = [ "root" ];

      sops = {
        secrets = {
          cloudflare.owner = "root";
          resendApiKey = {
            owner = "root";
            group = "smtp";
            mode = "0440";
          };
        };
      };

      environment.systemPackages = with pkgs; [
        vim
        wget
        busybox
        ethtool
        podman-tui
        smartmontools
        pv
        tmux
        slirp4netns
        lazydocker
        usbutils
        conmon
        runc
        powertop
        ryzen-monitor-ng
        nvtopPackages.nvidia
        rustic
      ];
    };
}
