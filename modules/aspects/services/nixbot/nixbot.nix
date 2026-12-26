{ inputs, ... }:
{
  # nixbot CI: Tangled → Mitchell's tack (./tack.nix) → nixbot's
  # Buildkite-compatible API. nixbot evaluates `checks` with nix-eval-jobs on
  # glass's own store, only builds attributes that are not cached yet, and
  # publishes Comin releases for host builds on main.
  den.aspects.services.nixbot.nixos =
    {
      config,
      lib,
      pkgs,
      self',
      ...
    }:
    let
      my = config.services.my.nixbot;
      tack = config.services.my.tangled-tack;
      knot = config.services.tangled.knot-rs.settings.server;
      domain = "nixbot.lab.keyruu.de";
      releaseDir = "/var/lib/nixos-releases";

      # Everything comes from the knot, which runs on this host. Its SSH
      # endpoint is the only way to read the private submodule, so the public
      # HTTPS URLs (the superproject's remote, and the relative submodule URLs
      # resolved against it) are rewritten to SSH on loopback.
      knotSsh = "/run/nixbot/knot";
      sshCommand = lib.concatStringsSep " " [
        "${pkgs.openssh}/bin/ssh"
        "-i ${knotSsh}/id"
        "-o IdentitiesOnly=yes"
        "-o UserKnownHostsFile=${knotSsh}/known_hosts"
        "-o StrictHostKeyChecking=yes"
      ];

      releaseHosts = lib.filter (name: name != "powder") (lib.attrNames inputs.self.nixosConfigurations);
      publish = pkgs.writeShellApplication {
        name = "nixbot-publish-release";
        runtimeInputs = [ self'.packages.publish-nixos-release ];
        text = ''
          attr=$1 project=$2 branch=$3 default_branch=$4 pr=$5
          host=''${attr##*.}
          if [[ $project != shinyflakes || -n $pr || $branch != "$default_branch" ]]; then
            exit 0
          fi
          hosts=" ${toString releaseHosts} "
          [[ $hosts == *" $host "* ]] || exit 0
          exec publish-nixos-release "$host" ${releaseDir}
        '';
      };
    in
    {
      imports = [ inputs.nixbot.nixosModules.nixbot ];

      sops.secrets = {
        nixbotTackApiToken = { };
        nixbotTackWebhookSecret = { };
        nixbotClientSecret = { };
        # ci-bot.keyruu.de knot key, shared with shinyflakes-update (which owns
        # the file); copied below by a root ExecStartPre
        ciBotKnotKey = { };
      };

      services.nixbot = {
        enable = true;
        inherit domain;
        inherit (my) port;
        # the registry's nginx vhost terminates TLS in front of the TCP port
        useHTTPS = true;
        nginx.enable = false;

        # nixbot's own nix-eval-jobs forces nix 2.35 components, which the
        # 2.36 sources in our nixpkgs no longer build against; nixpkgs'
        # package already carries everything its patches backport.
        packages.nix-eval-jobs = pkgs.nix-eval-jobs;
        # The eval pins the worktree by rev, which drops submodules unless the
        # flake ref asks for them; the sandboxed evaluator then fetches them
        # itself and needs the git config and SSH key (eval-submodules.patch).
        packages.nixbot =
          (config.services.nixbot.packages.python.pkgs.callPackage "${inputs.nixbot}/packages/nixbot.nix" {
            inherit (config.services.nixbot.packages) nix-eval-jobs;
          }).overridePythonAttrs
            (old: {
              patches = (old.patches or [ ]) ++ [ ./eval-submodules.patch ];
            });

        database.createLocally = true;
        buildSystems = [ "x86_64-linux" ];
        evalSystems = [ "x86_64-linux" ];
        # glass also runs every other service
        evalConcurrency = 1;
        evalWorkerCount = 2;
        evalMaxMemorySize = 4096;
        buildConcurrency = 4;

        oidc = {
          enable = true;
          name = "Pocket ID";
          discoveryUrl = "https://id.peeraten.net/.well-known/openid-configuration";
          clientId = "nixbot";
          clientSecretFile = config.sops.secrets.nixbotClientSecret.path;
        };
        # TODO: add "oidc:id.peeraten.net:<pocket-id sub>" after the first login
        # to allow rebuilds from the web UI; retries from Tangled work without it.
        admins = [ ];

        tangled = {
          enable = true;
          apiTokenFile = config.sops.secrets.nixbotTackApiToken.path;
          webhookSecretFile = config.sops.secrets.nixbotTackWebhookSecret.path;
          webhookUrl = "http://${config.services.mesh.ip}:${toString tack.port}/webhooks/buildkite";
          repositories.shinyflakes.url = "https://${knot.hostname}/keyruu.de/shinyflakes";
        };

        # Comin releases: after a host toplevel builds on main, the existing
        # publisher rebuilds it from the worktree (a cache hit), checks main's
        # tip on the knot, and replaces the host's manifest when it changed.
        postBuildSteps = [
          {
            name = "publish-release";
            command =
              let
                prop = name: inputs.nixbot.lib.interpolate "%(prop:${name})s";
              in
              [
                (lib.getExe publish)
                (prop "attr")
                (prop "project")
                (prop "branch")
                (prop "default_branch")
                (prop "pr_number")
              ];
          }
        ];
      };

      systemd.services.nixbot = {
        after = [ "knot-rs.service" ];
        wants = [ "knot-rs.service" ];
        environment = {
          GIT_CONFIG_COUNT = "2";
          GIT_CONFIG_KEY_0 = "url.ssh://git@127.0.0.1:2222/.insteadOf";
          GIT_CONFIG_VALUE_0 = "https://${knot.hostname}/";
          GIT_CONFIG_KEY_1 = "core.sshCommand";
          GIT_CONFIG_VALUE_1 = sshCommand;
          # bound into the eval sandbox by eval-submodules.patch
          NIXBOT_EVAL_RO_PATHS = knotSsh;
        };
        serviceConfig = {
          # The knot shares this host, so pin its host key straight from its
          # key file instead of trusting the first connection.
          ExecStartPre = [
            "+${pkgs.writeShellScript "nixbot-knot-ssh" ''
              set -eu
              ${pkgs.coreutils}/bin/install -d -m 0700 -o nixbot -g nixbot ${knotSsh}
              key=$(${pkgs.openssh}/bin/ssh-keygen -y -f ${knot.ssh_host_key_file})
              printf '[127.0.0.1]:2222 %s\n' "$key" > ${knotSsh}/known_hosts
              ${pkgs.coreutils}/bin/install -m 0400 -o nixbot -g nixbot \
                ${config.sops.secrets.ciBotKnotKey.path} ${knotSsh}/id
            ''}"
          ];
          SupplementaryGroups = [ "nixos-releases" ];
          ReadWritePaths = [ releaseDir ];
        };
      };

      # pipeline logs stream over SSE; buffering stalls them
      services.nginx.virtualHosts.${domain}.locations."/".extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 3600s;
        client_max_body_size 25m;
      '';

      services.my.nixbot = {
        title = "nixbot";
        description = "Nix CI for Tangled repos";
        port = 8790;
        inherit domain;
        oidc = {
          enable = true;
          redirectUris = [ "https://${domain}/auth/oidc/callback" ];
        };
        monitor.conditions = [ "[STATUS] == 403" ];
        proxy = {
          enable = true;
          whitelist.enable = true;
        };
      };

      # nixbot keeps its state in postgres and /var/lib/nixbot; builds are
      # reproducible from git, so no backup for the experiment.
    };
}
