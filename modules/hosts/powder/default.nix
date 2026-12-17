{
  den,
  inputs,
  ...
}:
{
  den.hosts.x86_64-linux.powder = {
    users.lucas = { };

    # Kanshi profiles auto-generated from this config + options.monitors.
    # Work monitors (the docks) are primary; the laptop screen is the
    # secondary — handle social while docked, solo when undocked.
    displays = {
      primary = [
        "home"
        "work"
      ];
      secondaries = [ "laptop" ];
      positions = {
        laptop = "0,0";
        home = "-320,-1440";
        work = "-411,-1544";
      };
    };
  };

  den.aspects.powder = {
    includes = [
      den.aspects.workstation.laptop
      den.aspects.workstation.tailmux
      den.aspects.workstation.secure-boot
      den.aspects.workstation.fprintd
      # Disabled: the iGPU inference froze the desktop. tool-guardian now uses a
      # cloud model (/guardian-model); re-add to run the local one again.
      # den.aspects.workstation.guard-model
    ];

    nixos =
      {
        pkgs,
        lib,
        ...
      }:
      {
        imports = [
          ./_disk.nix
          ./_aikido.nix
          ./_firefox-policies.nix
        ];

        nixpkgs.hostPlatform = "x86_64-linux";
        boot.kernelPackages = lib.mkForce pkgs.linuxPackages_7_3;

        # Keep Xe buffer restores from blocking Niri. Drop both patches once
        # the kernel ships two-pass locking.
        boot.kernelPatches = [
          {
            name = "drm-gpuvm-two-pass-locking";
            patch = pkgs.fetchurl {
              name = "bdb1dfac34bd.patch";
              url = "https://gitlab.freedesktop.org/drm/kernel/-/commit/bdb1dfac34bd8171cb613cbf787b1685d8c3fe77.diff";
              hash = "sha256-Uad62mMwtWVUf10sRK3U8r4WRhUy8h5EOp+mMmzeLZk=";
            };
          }
          {
            name = "drm-xe-lock-resident-buffers-last";
            patch = pkgs.fetchurl {
              name = "d420ec95e4b8.patch";
              url = "https://gitlab.freedesktop.org/drm/kernel/-/commit/d420ec95e4b8da12991b5dc467c21bc583f217e8.diff";
              hash = "sha256-yP6KDNs097bmd38gcQy+nHhxhD1zlUFqNFw7miM9mc8=";
            };
          }
        ];
        specialisation.stock-kernel.configuration.boot.kernelPatches = lib.mkForce [ ];

        hardware.facter.reportPath = ./facter.json;
        hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];

        # Let TLP follow the power source without other tools overriding its settings.
        powerManagement.powertop.enable = lib.mkForce false;
        services.auto-cpufreq.enable = lib.mkForce false;
        services.tlp.settings = {
          TLP_PERSISTENT_DEFAULT = lib.mkForce 0;
          TLP_AUTO_SWITCH = 1;
        };

        # The release publisher checks the flake host name, not the work hostname.
        system.name = "powder";
        networking.hostName = lib.mkForce "lucas-rott-linux";

        networking.nftables.enable = true;

        # Node ships its own CA bundle and ignores the system store, so Aikido's
        # MITM CA (pinned in _aikido.nix) would be rejected otherwise.
        environment.variables.NODE_EXTRA_CA_CERTS = "/etc/ssl/certs/ca-certificates.crt";

        networking.useDHCP = lib.mkForce false;
        networking.interfaces.wlp0s20f3.useDHCP = lib.mkForce false;

        services.libinput.enable = true;

        # Dash0 stays on the official client, with its existing state and policy.
        services.tailscale.enable = true;

        # Workstation packages migrated from blueprint's workstation.nix + wayland.nix
        # (those nixos modules aren't migrated to den yet — see phase 3 cleanup).
        environment.systemPackages = [ pkgs.distrobox ];

        # Host-level extras on top of den.batteries.define-user (which provisions
        # the OS user + home dir). wheel/networkmanager added by primary-user.
        users.users.lucas.extraGroups = [
          "networkmanager"
          "ydotool"
          "disk"
        ];

        documentation = {
          enable = true;
          doc.enable = false;
          man.enable = true;
          dev.enable = false;
          info.enable = false;
          nixos.enable = false;
        };
      };
    homeManager =
      {
        pkgs,
        inputs',
        self',
        ...
      }:
      {
        home.packages = with pkgs; [
          proton-vpn
          (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.gke-gcloud-auth-plugin ])
          inputs'.dash0-cli.packages.default
          inputs'.llm-agents.packages.orca
          self'.packages.orca-diff
        ];
      };
  };
}
