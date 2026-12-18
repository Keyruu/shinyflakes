{ inputs, lib, ... }:
let
  # kdl output block per monitor from the registry + `displays` layout.
  # Used as a transient default at niri startup; kanshi overrides once a
  # profile applies.
  mkOutputBlock =
    name: displays: monitors:
    let
      mon = monitors.${name};
      pos = displays.positions.${name} or "0,0";
      parts = lib.splitString "," pos;
      x = builtins.elemAt parts 0;
      y = builtins.elemAt parts 1;
      px = "x=" + x;
      py = "y=" + y;
      # niri rejects the @NNHz suffix in `mode`; kanshi accepts both.
      mode = lib.removeSuffix "Hz" mon.mode;
    in
    ''
      output "${mon.criteria}" {
          mode "${mode}"
          scale ${toString mon.scale}
          position ${px} ${py}
      }
    '';

  mkOutputBlocks =
    displays: monitors:
    lib.concatMapStringsSep "\n" (n: mkOutputBlock n displays monitors) (
      displays.primary ++ displays.secondaries
    );
in
{
  den.aspects.workstation.wm.niri = { host, ... }: {
    nixos =
      {
        pkgs,
        inputs',
        lib,
        ...
      }:
      let
        niri = inputs'.niri.packages.niri-unstable;
      in
      {
        services.xserver.enable = lib.mkForce false;

        services.displayManager.sessionPackages = [
          niri
        ];

        # mkDefault so a host/aspect can mkForce a different
        # greetd session command
        services.greetd.settings = {
          default_session.command = lib.mkDefault "${niri}/bin/niri-session";
          initial_session.command = lib.mkDefault "${niri}/bin/niri-session";
        };

        programs.niri = {
          enable = true;
          package = niri;
          useNautilus = true;
        };

        xdg.portal = {
          enable = true;
          wlr.enable = false;
          config = {
            niri = {
              "org.freedesktop.impl.portal.Secret" = "gnome-keyring";
              "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
              "org.freedesktop.impl.portal.Screenshot" = [ "gnome" ];
            };
          };
          extraPortals = with pkgs; [
            xdg-desktop-portal-gtk
            xdg-desktop-portal-gnome
          ];
        };
      };

    homeManager =
      {
        pkgs,
        inputs',
        config,
        ...
      }:
      let
        mirror = pkgs.writeShellApplication {
          name = "mirror";
          runtimeInputs = [
            pkgs.wl-mirror
            inputs'.niri.packages.niri-unstable
            pkgs.jq
          ];
          text = ''
            focused=$(niri msg --json focused-output | jq -r .name)
            other=$(niri msg --json outputs | jq -r --arg f "$focused" '.[] | select(.name != $f) | .name' | head -n1)
            exec wl-mirror --fullscreen-output "$focused" "$other"
          '';
        };
        toggle-scratchpad = pkgs.writeShellApplication {
          name = "toggle-scratchpad";
          runtimeInputs = [
            inputs'.dux-shell.packages.default
            inputs'.niri.packages.niri-unstable
            config.programs.kitty.package
            config.programs.zellij.package
            pkgs.coreutils
            pkgs.jq
          ];
          text = # bash
            ''
              here=$(niri msg -j workspaces | jq -er '.[] | select(.is_focused) | .id')
              # Ignore terminals already here when Dux recalls a different window.
              id=$(niri msg -j windows | jq -r --argjson here "$here" '
                first(.[] | select(.app_id == "scratchpad" and .is_floating and .workspace_id != $here) | .id) // empty')

              result=$(dms ipc call scratchpad toggle "")
              if [[ $result == SCRATCHPAD_SHOWN && -n $id ]]; then
                # Dux queues the move. Niri resolves percentages on the window's current output.
                for _ in {1..12}; do
                  if niri msg -j windows | jq -e --argjson id "$id" --argjson here "$here" \
                    'any(.[]; .id == $id and .workspace_id == $here and .is_floating)' >/dev/null; then
                    niri msg action set-window-width --id "$id" 88%
                    niri msg action set-window-height --id "$id" 88%
                    # Centering uses the size Kitty has committed, not the requested size.
                    sleep 0.1
                    exec niri msg action center-window --id "$id"
                  fi
                  sleep 0.025
                done
              fi
              [[ $result == SCRATCHPAD_EMPTY && ''${1:-} != --toggle-only ]] || exit 0

              # A freshly launched terminal only joins the pad when first parked.
              window=$(niri msg -j windows | jq -er '
                first(.[] | select(.app_id == "scratchpad") |
                  if .is_focused then "park" else .id end) // "launch"')
              case $window in
                launch) exec kitty --class scratchpad zellij attach --create scratchpad ;;
                park)   exec dms ipc call scratchpad move "" ;;
                *)      exec niri msg action focus-window --id "$window" ;;
              esac
            '';
        };
      in
      {
        imports = [
          inputs.niri.homeModules.niri
        ];

        home.pointerCursor = {
          enable = true;
          package = pkgs.phinger-cursors;
          name = "phinger-cursors-light";
          size = 20;
          gtk.enable = true;
        };

        home.packages = with pkgs; [
          xwayland-satellite
          wl-mirror
          toggle-scratchpad
        ];

        xdg.desktopEntries.mirror = {
          name = "Mirror Screen";
          exec = "${mirror}/bin/mirror";
          categories = [ "Utility" ];
          icon = "video-display";
        };

        programs.niri = {
          enable = true;
          package = inputs'.niri.packages.niri-unstable;

          config = # kdl
            ''
              ${lib.optionalString (host.displays != null) (mkOutputBlocks host.displays config.monitors)}

              xwayland-satellite {}

              spawn-at-startup "${pkgs.dbus}/bin/dbus-update-activation-environment" "--systemd" "--all"
              spawn-at-startup "clipse" "-listen"
              spawn-at-startup "1password" "--ozone-platform-hint=wayland" "--silent"

              cursor {
                  xcursor-size 20
                  xcursor-theme "phinger-cursors-light"
              }

              prefer-no-csd
              hotkey-overlay { skip-at-startup false; }
              screenshot-path "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"

              animations {}

              debug {
                  honor-xdg-activation-with-invalid-serial
              }

              workspace "browse"
              workspace "work"
              workspace "social"

              include "${./input.kdl}"
              include "${./layout.kdl}"
              include "${./window-rules.kdl}"
              include "${./binds.kdl}"
              include "${./alt-tab.kdl}"

              include optional=true "dms/layout.kdl"
              include optional=true "dms/colors.kdl"
              include optional=true "dms/cursor.kdl"
              include optional=true "dms/wpblur.kdl"
            '';
        };
      };
  };
}
