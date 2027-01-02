{ ... }:
{
  # Reviews and repairs the update/* branches with a coding agent. Separate from
  # the updater, which never waits for it; see docs/updates.md.
  den.aspects.services.shinyflakes-update = {
    nixos =
      {
        config,
        pkgs,
        self',
        ...
      }:
      let
        user = "shinyflakes-update-agent";
        remote = "ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes";
        botHandle = "ci-bot.keyruu.de";
        gitConfig = pkgs.writeText "${user}.gitconfig" ''
          [core]
            sshCommand = ssh -i /run/credentials/${user}.service/knot-key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
        '';
        run = pkgs.writeShellApplication {
          name = "${user}-run";
          runtimeInputs = [
            pkgs.git
            pkgs.openssh
            self'.packages.tangled-cli
            self'.packages.shinyflakes-update-agent
          ];
          text = ''
            repo="$STATE_DIRECTORY/repo"
            if [ ! -d "$repo/.git" ]; then
              git clone --quiet ${remote} "$repo"
            fi
            login() {
              TANGLED_PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/tangled") tangled auth login ${botHandle}
            }
            login || { sleep 15; login; } || { sleep 30; login; }
            GITHUB_TOKEN=$(cat "$CREDENTIALS_DIRECTORY/github")
            OPENCODE_API_KEY=$(cat "$CREDENTIALS_DIRECTORY/opencode")
            export GITHUB_TOKEN OPENCODE_API_KEY
            exec shinyflakes-update-agent --repo "$repo" --state "$STATE_DIRECTORY/state.json"
          '';
        };
      in
      {
        users.users.${user} = {
          isSystemUser = true;
          group = user;
          home = "/var/lib/${user}";
        };
        users.groups.${user} = { };

        # The other secrets are declared by the updater.
        sops.secrets.opencodeGoKey = { };

        systemd.services.${user} = {
          description = "Review and repair dependency update branches";
          after = [
            "network-online.target"
            "knot-rs.service"
          ];
          wants = [ "network-online.target" ];
          environment = {
            GIT_CONFIG_GLOBAL = "${gitConfig}";
            HOME = "/var/lib/${user}";
            XDG_CACHE_HOME = "/var/cache/${user}";
            TANGLED_STATE_DIR = "/run/${user}/tangled";
            TANGLED_INTERACTIVE = "never";
          };
          serviceConfig = {
            Type = "oneshot";
            User = user;
            Group = user;
            ExecStart = "${run}/bin/${user}-run";
            LoadCredential = [
              "github:${config.sops.secrets.ciGithubToken.path}"
              "knot-key:${config.sops.secrets.ciBotKnotKey.path}"
              "tangled:${config.sops.secrets.ciBotAppPassword.path}"
              "opencode:${config.sops.secrets.opencodeGoKey.path}"
            ];
            StateDirectory = user;
            StateDirectoryMode = "0700";
            CacheDirectory = user;
            RuntimeDirectory = user;
            RuntimeDirectoryMode = "0700";
            TimeoutStartSec = "6h";
            Nice = 15;
            IOSchedulingClass = "idle";
            # The agent's jail is a user namespace with its own /proc. The kernel
            # refuses that if parts of /proc are covered, so no RestrictNamespaces
            # and no ProtectKernelTunables here.
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelModules = true;
            LockPersonality = true;
          };
        };

        systemd.timers.${user} = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            # often, because it also picks up CI failures; idle runs only ask the
            # knot and nixbot
            OnCalendar = "hourly";
            RandomizedDelaySec = "10m";
            Persistent = true;
          };
        };
      };
  };
}
