{ den, inputs, ... }:
{
  den.aspects.workstation.gaming = {
    nixos = { user, pkgs, ... }: {
      imports = [
        inputs.nix-gaming.nixosModules.platformOptimizations
      ];

      # FIXME: lutris still needs gtk2 (broken, nixpkgs#410814) until
      # https://github.com/NixOS/nixpkgs/pull/582210 is in our pin.
      nixpkgs.config.problems.handlers."gtk+".broken = "warn";

      programs = {
        steam = {
          enable = true;
          platformOptimizations.enable = true;
          extraCompatPackages = [ pkgs.proton-ge-bin ];
          remotePlay.openFirewall = true;
          dedicatedServer.openFirewall = true;
          localNetworkGameTransfers.openFirewall = true;
        };

        gamemode = {
          enable = true;
          enableRenice = true;
          settings = {
            general = {
              reaper_freq = 5;
              desiredgov = "performance";
              renice = 10;
              ioprio = 0;
              # gamemode sends an org.freedesktop.ScreenSaver inhibit; niri owns that name and
              # pauses idle, so DMS won't lock/suspend mid-game (controller input isn't "activity")
              inhibit_screensaver = 1;
              disable_splitlock = 1;
            };
            gpu = {
              apply_gpu_optimisations = "accept-responsibility";
              gpu_device = 1;
              amd_performance_level = "high";
            };
          };
        };

        gamescope.enable = true;

        # for minecraft
        java.enable = true;
      };

      users.users.${user.userName}.extraGroups = [ "gamemode" ];

      hardware = {
        graphics = {
          enable = true;
          enable32Bit = true;

          # Add vulkan video encoding support
          extraPackages = with pkgs; [
            libva
          ];
        };

        # Xbox wireless controller driver
        xone.enable = true;
      };

      programs.gpu-screen-recorder.enable = true;

      environment.systemPackages = with pkgs; [
        vulkan-tools
        vulkan-loader
        vulkan-validation-layers
        vulkan-extension-layer
        protontricks
        winetricks
        protonplus
        libva-utils
        # FIXME: openldap broken https://github.com/NixOS/nixpkgs/issues/513245
        # lutris-free
        # (bottles.override { removeWarningPopup = true; })
        (wineWow64Packages.full.override {
          wineRelease = "staging";
          mingwSupport = true;
        })
        ludusavi
      ];
    };

    includes = [
      (den.batteries.unfree [
        "wowup-cf"
      ])
    ];
    homeManager =
      { pkgs, ... }:
      {
        # FIXME: Home Manager uses its own nixpkgs, so it needs the gtk2
        # workaround too (nixpkgs#410814, PR 582210).
        nixpkgs.config.problems.handlers."gtk+".broken = "warn";

        home.packages = with pkgs; [
          prismlauncher # Minecraft launcher
          # kdePackages.kdenlive # for editing obs clips
          mangohud
          wowup-cf
        ];

        # makes steam download a lot faster
        home.file.".steam/steam/steam_dev.cfg".text = ''
          @nClientDownloadEnableHTTP2PlatformLinux 0
          @fDownloadRateImprovementToAddAnotherConnection 1.0
        '';

        xdg = {
          configFile."MangoHud/MangoHud.conf".text = ''
            toggle_fps_limit=F1
            toggle_hud=Shift_R+F12
            toggle_preset=Shift_R+F10

            legacy_layout=false
            background_alpha=0.3
            round_corners=8
            position=top-left
            font_size=20

            preset=1,2
          '';

          configFile."MangoHud/presets.conf".text = ''
            [preset 1]
            fps
            fps_only=1

            [preset 2]
            gpu_stats
            gpu_temp
            gpu_load_change
            cpu_stats
            cpu_temp
            cpu_load_change
            core_load_change
            vram
            ram
            fps
            show_fps_limit
            gamemode
            frame_timing=1
          '';

          # fix tmodloader steam join issue
          desktopEntries = {
            tmodloader = {
              name = "tModLoader-fixed";
              exec = "steam-run ./start-tModLoader.sh";
              settings = {
                Path = "/home/lucas/.local/share/Steam/steamapps/common/tModLoader";
              };
              categories = [ "Game" ];
              icon = "terraria";
            };
          };
        };

        programs.lutris.enable = true;

        programs.obs-studio = {
          enable = true;
          plugins = with pkgs.obs-studio-plugins; [
            obs-vaapi
            obs-vkcapture
            obs-websocket
          ];
        };
      };
  };
}
