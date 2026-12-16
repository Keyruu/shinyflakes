{ den, inputs, ... }:
{
  den.aspects.lucas = { host, ... }: {
    includes = [
      den.batteries.define-user
      den.batteries.primary-user

      # Projects user-relevant classes (like homeManager) from the host’s aspect tree onto users who opt in.
      # Any homeManager key defined in the host aspect is forwarded to the user’s home-manager evaluation.
      den.batteries.host-aspects

      # Sets the user’s login shell at both OS and Home Manager levels.
      # Enables programs.<shell>.enable and sets users.users.<name>.shell.
      (den.batteries.user-shell "fish")

      (den.batteries.unfree [
        "obsidian"
        "slack"
        "chapterskip"
        "bambu-studio"
        "sunbird"
      ])

      den.aspects.core.default

      den.aspects.browsers.default

      den.aspects.terminals.default

      den.aspects.shell.default

      den.aspects.editors.default

      den.aspects.tools.default

      den.aspects.workstation.default

      den.aspects.options.kanshi.monitors

      den.aspects.agents.pi
      den.aspects.agents.claude-code
    ];

    homeManager =
      {
        pkgs,
        inputs',
        self',
        ...
      }:
      let
        stable = import inputs.nixpkgs-stable { inherit (pkgs.stdenv.hostPlatform) system; };
      in
      {
        xdg.desktopEntries.bambu-studio = {
          name = "Bambu Studio";
          exec = "bambu-studio";
          genericName = "3D Printing Software";
          categories = [ "Graphics" ];
        };

        xdg.desktopEntries.discord = {
          name = "Discord";
          exec = "sunbird %U";
          icon = "discord";
          genericName = "Discord";
          settings.StartupWMClass = "com.discord.libdiscord";
          categories = [
            "Network"
            "InstantMessaging"
          ];
          mimeType = [ "x-scheme-handler/discord" ];
        };

        xdg.mimeApps = {
          enable = true;
          defaultApplications = {
            "text/html" = "browser-picker.desktop";
            "x-scheme-handler/http" = "browser-picker.desktop";
            "x-scheme-handler/https" = "browser-picker.desktop";
            "x-scheme-handler/discord" = "discord.desktop";
            "x-scheme-handler/sgnl" = "signal.desktop";
            "x-scheme-handler/signalcaptcha" = "signal.desktop";
            "video/mp4" = "mpv.desktop";
            "video/vnd.avi" = "mpv.desktop";
            "image/jpeg" = "imv.desktop";
            "image/png" = "imv.desktop";
            "image/svg+xml" = "imv.desktop";
            "text/plain" = "dev.zed.Zed.desktop";
          };
        };

        programs.home-manager.enable = true;

        services.playerctld.enable = true;

        home.packages = with pkgs; [
          # development
          python3
          lua
          nodejs
          actionlint
          git
          zig
          go # go lang
          go-task # task runner
          yarn
          air
          templ
          golangci-lint
          delve
          bun
          deploy-rs
          sshs
          termshark
          k6
          sops
          yaml-language-server
          hyperfine
          tmux
          ripgrep
          fd
          pnpm_11
          just
          goreleaser
          nixfmt
          treefmt
          cachix
          gnupg
          nil
          jq
          yq
          nb
          gh # github cli
          awscli2
          kubernetes-helm
          kubectx
          kubectl
          uv
          impala
          biome
          inputs'.tack.packages.default

          # ai bullshit
          inputs'.llm-agents.packages.rtk
          inputs'.llm-agents.packages.codex

          # gui apps
          obsidian
          pavucontrol
          pulseaudio # pactl
          # FIXME: broken on unstable https://github.com/NixOS/nixpkgs/issues/493843
          stable.calibre
          localsend
          element-desktop
          diebahn
          (pkgs.callPackage ../../packages/sunbird.nix { })
          slack
          signal-desktop
          thunderbird
          self'.packages.flectar-mail
          vlc
          flatpak
          libreoffice-qt
          blender
          inkscape
          # prebuilt AppImages; the nixpkgs build is unfree and so never substituted
          self'.packages.bambu-studio

          # cli apps
          glow # render markdown on the cli
          act # run github actions locally
          ansible # automation
          aws-iam-authenticator # aws
          dua # disk usage analyzer
          htop
          lsd # better ls
          gnumake
          postgresql
          sqlite
          starship
          btop
          devenv
          yt-dlp
          colmena
          # FIXME: harlequin broken on unstable
          # harlequin
          lsof
          wtype
          wireguard-tools
          espflash
          systemctl-tui
          bluetui
          aichat
          # vdhcoapp
          rustc
          cargo
          clang

          # devops
          dive # docker image explorer
          stern
          cilium-cli
          hubble
          eksctl # aws
          hcloud # hetzner cloud
          rclone
          opentofu # terraform sucks
          # terragrunt

          # tui
          spotify-player

          # http
          curl
          wget
          httpie

          # funny stuff
          asciiquarium
          cowsay
          cmatrix
          fortune
          lolcat

          # utils
          gnused
          watch
          tree
          inetutils
          aria2
          rsync
          ffmpeg-full
          nix-diff
          p7zip
          nixd
          clang-tools
          kotlin-language-server
          terraform-ls
          stylua
          bubblewrap
          socat
          wireguard-tools
          tree-sitter
          zerotierone
          feishin
          # Upstream 1.17.0 passes the GTK wrapper arguments as a literal shell variable.
          (inputs'.high-tide.packages.high-tide.overrideAttrs {
            patches = [ ../../packages/high-tide-mpris.patch ];
            makeWrapperArgs = [ ];
            inherit (pkgs.high-tide) preFixup;
          })
          # FIXME: winboat fails to compile
          # winboat
          jira-cli-go
          kdePackages.kdenlive
          kdePackages.kwave
          tea
          plezy

          # self'.packages.numr
          self'.packages.wg-peer
          self'.packages.mesh-expose
          self'.packages.mdbook-to-epub
          self'.packages.llms-to-epub
          self'.packages.forge-pr
          self'.packages.hx
        ];
      };
  };
}
