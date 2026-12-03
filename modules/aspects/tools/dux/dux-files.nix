{ inputs, ... }:
{
  den.aspects.tools.dux.files = {
    # file picker at system level: the HM portal option writes a user portals.conf that
    # would shadow niri's system one (Secret/ScreenCast/Screenshot mappings)
    nixos =
      { inputs', ... }:
      {
        xdg.portal = {
          extraPortals = [ inputs'.dux-files.packages.default ];
          config.niri."org.freedesktop.impl.portal.FileChooser" = [ "dfiles" ];
        };
        # GTK3 apps (firefox/zen) only use the portal file chooser when asked
        environment.sessionVariables.GTK_USE_PORTAL = "1";
      };

    homeManager =
      { inputs', ... }:
      {
        imports = [
          inputs.dux-files.homeModules.dux-files
        ];

        programs.dux-files = {
          enable = true;
          # module default rebuilds against our pkgs; the flake's own build hits nix-cache.duxlabs.dev
          package = inputs'.dux-files.packages.default;
          # keeps a hidden instance running so windows open instantly (pairs with closeBehavior = "hide")
          systemd.enable = true;

          # shortcut: Nix owns ui-settings.json (read-only), so changes made in the settings UI don't persist
          settings = {
            # built-in vim layer: hjkl, gg/G, H/L back/forward, gt/gT tabs, v select, J/K extend,
            # y/x/p copy/cut/paste, d trash, D delete, r rename, u undo, . hidden, s sidebar, / search
            vimKeys = true;
            terminal = "kitty";

            themeMode = "dark";
            # "auto" picks up DMS's published colors
            colorSource = "auto";
            blurEnabled = true;
            windowTitleBars = false;
            density = "compact";

            closeBehavior = "hide";
            startupFolder = "home";
            defaultView = "list";
            foldersFirst = true;
            hiddenLast = true;
            showHidden = false;
            dateFormat = "iso";

            clickToOpen = "double";
            confirmTrash = false; # trash is undoable with u
            archiveOpen = "browse";

            searchExcludes = [
              "node_modules"
              ".git"
              ".direnv"
              "result"
              "target"
            ];
          };
        };
      };
  };
}
