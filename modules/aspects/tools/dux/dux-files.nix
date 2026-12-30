{ inputs, ... }:
let
  # dux-files follows the root nixpkgs, unlike the other dux pins, so its flake
  # build misses nix-cache.duxlabs.dev. Build it against the nixpkgs locked by
  # dux-shell to match the cached upstream build instead of compiling
  # dux-qt-runtime from source.
  dux-files-for =
    system:
    inputs.dux-files.lib.mkDfiles inputs.dux-shell.inputs.nixpkgs.legacyPackages.${system};
in
{
  den.aspects.tools.dux.files = {
    # file picker at system level: the HM portal option writes a user portals.conf that
    # would shadow niri's system one (Secret/ScreenCast/Screenshot mappings)
    nixos =
      { pkgs, ... }:
      {
        xdg.portal = {
          extraPortals = [ (dux-files-for pkgs.stdenv.hostPlatform.system) ];
          config.niri."org.freedesktop.impl.portal.FileChooser" = [ "dfiles" ];
        };
        # GTK3 apps (firefox/zen) only use the portal file chooser when asked
        environment.sessionVariables.GTK_USE_PORTAL = "1";
      };

    homeManager =
      { pkgs, ... }:
      {
        imports = [
          inputs.dux-files.homeModules.dux-files
        ];

        programs.dux-files = {
          enable = true;
          package = dux-files-for pkgs.stdenv.hostPlatform.system;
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
