{ ... }:
{
  # Daily dependency updates: regenerates update/* branches on the knot.
  # Config lives in the repo (updates.toml); see docs/updates.md.
  den.aspects.services.shinyflakes-update = {
    nixos =
      {
        config,
        pkgs,
        self',
        ...
      }:
      let
        user = "shinyflakes-update";
        home = "/var/lib/${user}";
        # The knot runs on this host; submodules resolve relative to this remote.
        remote = "ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes";
        knotHostKey = config.services.tangled.knot-rs.settings.server.ssh_host_key_file;
        # Pin the knot's host key instead of trusting it on first use. Runs as
        # root: the private key is only readable by the knot.
        knownHosts = pkgs.writeShellScript "shinyflakes-update-known-hosts" ''
          set -euo pipefail
          key=$(${pkgs.openssh}/bin/ssh-keygen -y -f ${knotHostKey})
          printf '[knot.lab.keyruu.de]:2222 %s\n' "$key" > ${home}/known_hosts
          chown ${user}:${user} ${home}/known_hosts
          chmod 0644 ${home}/known_hosts
        '';
        gitConfig = pkgs.writeText "shinyflakes-update.gitconfig" ''
          [core]
            sshCommand = ssh -i ${config.sops.secrets.shinyflakesUpdateKnotKey.path} -o IdentitiesOnly=yes -o UserKnownHostsFile=${home}/known_hosts -o StrictHostKeyChecking=yes
        '';
        run = pkgs.writeShellApplication {
          name = "shinyflakes-update-run";
          runtimeInputs = [
            pkgs.git
            pkgs.openssh
            self'.packages.shinyflakes-update
          ];
          text = ''
            repo="$STATE_DIRECTORY/repo"
            if [ ! -d "$repo/.git" ]; then
              git clone --quiet ${remote} "$repo"
            fi
            GH_TOKEN=$(cat "$CREDENTIALS_DIRECTORY/github")
            GITHUB_TOKEN=$GH_TOKEN
            export GH_TOKEN GITHUB_TOKEN
            exec shinyflakes-update --repo "$repo" --allow-dirty
          '';
        };
      in
      {
        users.users.${user} = {
          isSystemUser = true;
          group = user;
          inherit home;
        };
        users.groups.${user} = { };

        # glass's resolvers include 1.1.1.1, where the public wildcard sends
        # this name to Cloudflare; the knot listens here on [::]:2222.
        networking.hosts = {
          "127.0.0.1" = [ "knot.lab.keyruu.de" ];
          "::1" = [ "knot.lab.keyruu.de" ];
        };

        sops.secrets = {
          # Knot access for the repo and its submodules: add its public key to
          # the Tangled account that owns them (push on shinyflakes, read on
          # privateflakes).
          shinyflakesUpdateKnotKey.owner = user;
          # GitHub API rate limits for tack and release lookups (no scopes needed).
          shinyflakesUpdateGithubToken = { };
        };

        systemd.services.shinyflakes-update = {
          description = "Push dependency update branches to the knot";
          after = [
            "network-online.target"
            "knot-rs.service"
          ];
          wants = [ "network-online.target" ];
          environment = {
            GIT_CONFIG_GLOBAL = "${gitConfig}";
            HOME = home;
            XDG_CACHE_HOME = "/var/cache/${user}";
          };
          serviceConfig = {
            Type = "oneshot";
            User = user;
            Group = user;
            ExecStartPre = "+${knownHosts}";
            ExecStart = "${run}/bin/shinyflakes-update-run";
            LoadCredential = [ "github:${config.sops.secrets.shinyflakesUpdateGithubToken.path}" ];
            StateDirectory = user;
            CacheDirectory = user;
            TimeoutStartSec = "3h";
            Nice = 10;
            IOSchedulingClass = "idle";
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            RestrictNamespaces = true;
            LockPersonality = true;
          };
        };

        systemd.timers.shinyflakes-update = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 04:00";
            RandomizedDelaySec = "1h";
            Persistent = true;
          };
        };
      };
  };
}
