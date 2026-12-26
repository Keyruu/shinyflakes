{ inputs, ... }:
{
  # nixbot CI: Tangled → Mitchell's tack (./tack.nix) → nixbot's
  # Buildkite-compatible API. nixbot evaluates `checks` with iets's
  # nix-eval-jobs on glass's own store, only builds attributes that are not cached yet, and
  # publishes Comin releases for host builds on main, and pushes the
  # public-cache package set to cache.keyruu.de.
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
      # public through shard's caddy (modules/aspects/server/proxy.nix)
      domain = "nixbot.keyruu.de";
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

      # iets keeps its evaluation cache here between runs; the eval sandbox's
      # HOME is a tmpfs (eval-iets.patch binds this directory in)
      ietsCache = "/var/cache/nixbot-iets";

      # iets answers to `nix-eval-jobs` with the same flags and JSON lines,
      # and caches evaluations across runs. The nixbot package takes the
      # evaluator's `nix` from `.nix`.
      nixEvalJobs =
        pkgs.runCommand "nix-eval-jobs-iets"
          {
            passthru.nix = config.nix.package;
            meta.mainProgram = "nix-eval-jobs";
          }
          ''
            mkdir -p $out/bin
            ln -s ${config.nix.package}/bin/nix-eval-jobs $out/bin/nix-eval-jobs
          '';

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

      # The allowlisted packages (packages.public-cache) go to the public R2
      # cache through the local niks3 server, pinned so its GC keeps them.
      publishPackages = pkgs.writeShellApplication {
        name = "nixbot-publish-packages";
        runtimeInputs = [ config.services.niks3.package ];
        text = ''
          attr=$1 project=$2 branch=$3 default_branch=$4 pr=$5 out=$6
          if [[ $project != shinyflakes || -n $pr || $branch != "$default_branch" || ''${attr##*.} != public-cache ]]; then
            exit 0
          fi
          # niks3 attaches local build logs when it can read them; the cache is public
          if [[ -x /nix/var/log/nix/drvs ]]; then
            echo 'Refusing public upload: /nix/var/log/nix/drvs is readable' >&2
            exit 1
          fi
          export NIKS3_SERVER_URL=http://${config.services.niks3.httpAddr}
          export NIKS3_AUTH_TOKEN_FILE=$CREDENTIALS_DIRECTORY/niks3-token
          exec niks3 push --pin public-packages "$out"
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

        packages.nix-eval-jobs = nixEvalJobs;
        # The eval pins the worktree by rev, which drops submodules unless the
        # flake ref asks for them; the sandboxed evaluator then fetches them
        # itself and needs the git config and SSH key (eval-submodules.patch).
        packages.nixbot =
          (config.services.nixbot.packages.python.pkgs.callPackage "${inputs.nixbot}/packages/nixbot.nix" {
            inherit (config.services.nixbot.packages) nix-eval-jobs;
          }).overridePythonAttrs
            (old: {
              patches = (old.patches or [ ]) ++ [
                ./eval-submodules.patch
                ./eval-iets.patch
              ];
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
        postBuildSteps =
          let
            prop = name: inputs.nixbot.lib.interpolate "%(prop:${name})s";
            buildProps = map prop [
              "attr"
              "project"
              "branch"
              "default_branch"
              "pr_number"
            ];
          in
          [
            {
              name = "publish-release";
              command = [ (lib.getExe publish) ] ++ buildProps;
            }
            {
              name = "publish-packages";
              command = [ (lib.getExe publishPackages) ] ++ buildProps ++ [ (prop "out_path") ];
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
          # bound writable, and the IETS_* variables passed, by eval-iets.patch
          NIXBOT_EVAL_RW_PATHS = ietsCache;
          IETS_CACHE_DIR = ietsCache;
          # nixbot roots what it builds in --gc-roots-dir itself
          IETS_CONFIG = "build-gc-root = false";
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
          # niks3's upload token, for publish-packages
          LoadCredential = [ "niks3-token:${config.sops.secrets.niks3ApiToken.path}" ];
          # niks3 would attach local build logs to the public cache; nixbot
          # streams build output itself and never reads them
          InaccessiblePaths = [ "-/nix/var/log/nix/drvs" ];
          CacheDirectory = baseNameOf ietsCache;
          CacheDirectoryMode = "0700";
        };
      };

      systemd.services.nixbot-iets-gc = {
        description = "Expire nixbot's unused iets cache entries before nightly Nix GC";
        startAt = "23:30";
        serviceConfig = {
          Type = "oneshot";
          # iets requires the cache owner's UID
          User = "nixbot";
          ExecStart = "${config.iets.package}/bin/iets cache gc --ttl 3 --cache-dir ${ietsCache}";
        };
      };

      # Public and read-only for anonymous visitors: shard's caddy reaches the
      # socket over the mesh, and tack keeps using loopback.
      # Upstream listens on the bare port (all addresses) via socketConfig;
      # replace that rather than adding listenStreams, which would collide.
      systemd.sockets.nixbot.socketConfig = {
        ListenStream = lib.mkForce [
          "127.0.0.1:${toString my.port}"
          "${config.services.mesh.ip}:${toString my.port}"
        ];
        # the mesh address may not exist yet when sockets start at boot
        FreeBind = true;
      };
      networking.firewall.allowedTCPPorts = [ my.port ];

      services.my.nixbot = {
        title = "nixbot";
        description = "Nix CI for Tangled repos";
        port = 8790;
        inherit domain;
        oidc = {
          enable = true;
          redirectUris = [ "https://${domain}/auth/oidc/callback" ];
        };
      };

      # nixbot keeps its state in postgres and /var/lib/nixbot; builds are
      # reproducible from git, so no backup for the experiment.
    };
}
