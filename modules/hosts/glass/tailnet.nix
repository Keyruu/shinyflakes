{ ... }:
{
  # glass is the tailnet's subnet router for the home LAN. The pre-auth key is
  # single-use, root-only and rendered to /run by sops at activation. Shard
  # imports the same secret into headscale (see server/headscale.nix).
  den.aspects.glass.nixos =
    { config, pkgs, ... }:
    let
      inherit (config.services) mesh tailscale;

      authFile = config.sops.secrets.glassTailnetAuthKey.path;
    in
    {
      sops.secrets.glassTailnetAuthKey = {
        # Only a changed key restarts a joined node, which then exits idle.
        restartUnits = [ "glass-tailnet-join.service" ];
      };

      services.tailscale = {
        enable = true;
        useRoutingFeatures = "server";
        # No home-router port forward. DERP covers peers that can't connect directly.
        openFirewall = false;
      };

      # Not services.tailscale.authKeyFile: that unit expands the key into the
      # `tailscale up` argv and re-sends it on every tailscaled start. `file:`
      # has tailscale read the file itself, and a spent key is never re-sent to
      # a node that is already enrolled.
      systemd.services.glass-tailnet-join = {
        description = "Join glass to the tailnet as a tag:router subnet router";
        after = [
          "tailscaled.service"
          "network-online.target"
        ];
        wants = [
          "tailscaled.service"
          "network-online.target"
        ];
        wantedBy = [ "multi-user.target" ];
        unitConfig.ConditionPathExists = authFile;
        # No start limit: headscale and shard's key import can come up later
        # than glass, and a SOPS key change must be able to re-trigger the
        # retry without a manual restart.
        startLimitIntervalSec = 0;
        path = [
          pkgs.coreutils
          pkgs.jq
          tailscale.package
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = 30;
          TimeoutStartSec = "6min";
        };
        script = ''
          set -eu

          # tailscaled may still be settling. An enrolled node needs nothing:
          # its prefs (login server, advertised routes) live in
          # /var/lib/tailscale, so a reboot rejoins without touching the key.
          state=
          for _ in $(seq 60); do
            state=$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // empty' || true)
            case "$state" in
              Running) exit 0 ;;
              NeedsLogin | NeedsMachineAuth | Stopped) break ;;
            esac
            sleep 1
          done
          case "$state" in
            NeedsLogin | NeedsMachineAuth | Stopped) ;;
            *)
              echo "glass-tailnet-join: tailscaled stayed in state ''${state:-unknown}" >&2
              exit 1
              ;;
          esac

          # The key supplies tag:router. If it expires or is spent, provision
          # and import a fresh key before retrying enrollment.
          tailscale up \
            --login-server=https://headscale.peeraten.net \
            --advertise-routes=${mesh.networks.home} \
            --auth-key="file:${authFile}" \
            --timeout=120s
        '';
      };
    };
}
