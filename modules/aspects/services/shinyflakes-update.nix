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
        # opens the pull requests; matches `[pulls].author` in updates.toml
        botHandle = "ci-bot.keyruu.de";
        # The knot's host key is pinned in /etc/ssh/ssh_known_hosts
        # (tangled/knot.nix).
        gitConfig = pkgs.writeText "shinyflakes-update.gitconfig" ''
          [core]
            sshCommand = ssh -i /run/credentials/${user}.service/knot-key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
        '';
        run = pkgs.writeShellApplication {
          name = "shinyflakes-update-run";
          runtimeInputs = [
            pkgs.git
            pkgs.openssh
            pkgs.skopeo
            self'.packages.tangled-cli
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
            # A fresh session per run, kept in the runtime directory; the
            # password only reaches this one command. A failed login leaves
            # the branches updating and fails the pull request steps.
            login() {
              TANGLED_PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/tangled") tangled auth login ${botHandle}
            }
            if ! { login || { sleep 15; login; } || { sleep 30; login; }; }; then
              echo "tangled login as ${botHandle} failed" >&2
            fi
            # Higher pull limits on Docker Hub; anonymous access still works.
            # The session ends up in XDG_RUNTIME_DIR, like Tangled's.
            if ! skopeo login --username keyruu --password-stdin docker.io <"$CREDENTIALS_DIRECTORY/docker"; then
              echo "docker.io login failed, continuing without" >&2
            fi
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
          # ci-bot.keyruu.de knot key (push on shinyflakes, read on
          # privateflakes), shared with nixbot; both load it as a credential.
          ciBotKnotKey = { };
          # GitHub API rate limits for tack and release lookups (no scopes needed).
          ciGithubToken = { };
          # App password of ci-bot.keyruu.de on pds.keyruu.de, for Tangled
          # pull requests.
          ciBotAppPassword = { };
          # Docker Hub access of keyruu, for higher rate limits.
          updaterDockerPassword = { };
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
            # skopeo looks for auth.json here; its fallback, /run/containers,
            # is only readable by root.
            XDG_RUNTIME_DIR = "/run/${user}";
            TANGLED_STATE_DIR = "/run/${user}/tangled";
            TANGLED_INTERACTIVE = "never";
          };
          serviceConfig = {
            Type = "oneshot";
            User = user;
            Group = user;
            ExecStart = "${run}/bin/shinyflakes-update-run";
            LoadCredential = [
              "github:${config.sops.secrets.ciGithubToken.path}"
              "knot-key:${config.sops.secrets.ciBotKnotKey.path}"
              "tangled:${config.sops.secrets.ciBotAppPassword.path}"
              "docker:${config.sops.secrets.updaterDockerPassword.path}"
            ];
            StateDirectory = user;
            CacheDirectory = user;
            RuntimeDirectory = user;
            RuntimeDirectoryMode = "0700";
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
            # after the nightly backups, which start at 04:00
            OnCalendar = "*-*-* 06:00";
            RandomizedDelaySec = "1h";
            Persistent = true;
          };
        };
      };
  };
}
