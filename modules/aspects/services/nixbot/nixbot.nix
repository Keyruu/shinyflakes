{ inputs, ... }:
{
  # nixbot CI: Tangled → Mitchell's tack (./tack.nix) → nixbot's
  # Buildkite-compatible API. nixbot rebuilds missing patched pins, evaluates
  # `checks` with iets's nix-eval-jobs on glass's own store, only builds
  # attributes that are not cached yet, and
  # publishes Comin releases for host builds on main, and pushes the
  # public-cache package set to cache.keyruu.de.
  den.aspects.services.nixbot.nixos =
    {
      config,
      lib,
      pkgs,
      inputs',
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
      # resolved against it) are rewritten to SSH on loopback. The knot's
      # host key is pinned in /etc/ssh/ssh_known_hosts (tangled/knot.nix).
      sshCommand = lib.concatStringsSep " " [
        "${pkgs.openssh}/bin/ssh"
        "-i /run/credentials/nixbot.service/knot-key"
        "-o IdentitiesOnly=yes"
        "-o StrictHostKeyChecking=yes"
      ];

      # iets keeps its evaluation cache here between runs; the eval sandbox's
      # HOME is a tmpfs, so it's bound in writable (evalWritablePaths)
      ietsCache = "/var/cache/nixbot-iets";

      # iets answers to `nix-eval-jobs` with the same flags and JSON lines,
      # and caches evaluations across runs. The nixbot package takes the
      # evaluator's `nix` from `.nix`.
      #
      # Patched pins are locked as store paths that evaluation never builds, so
      # a patch changed on another machine is missing here until tack rebuilds
      # it. This runs in the eval sandbox, in the checkout. A failure only
      # warns: evaluation still fails if a tree it needs is missing.
      nixEvalJobs = pkgs.writeShellApplication {
        name = "nix-eval-jobs";
        runtimeInputs = [
          inputs'.tack.packages.default
          config.nix.package
        ];
        passthru.nix = config.nix.package;
        text = ''
          if [[ -e .tack/pins.toml ]]; then
            # stdout is for the evaluator's JSON lines
            tack materialize >&2 || echo 'warning: tack materialize failed' >&2
          fi
          exec ${config.nix.package}/bin/nix-eval-jobs "$@"
        '';
      };

      publish = pkgs.writeShellApplication {
        name = "nixbot-publish-release";
        runtimeInputs = [ self'.packages.publish-nixos-release ];
        text = ''
          attr=$1 project=$2 branch=$3 default_branch=$4 pr=$5 out=$6 revision=$7
          # project is nixbot's owner/repo
          host=''${attr##*.}
          # Host toplevels are checks.<system>.<host> (see modules/checks.nix).
          if [[ $project != keyruu.de/shinyflakes || -n $pr || $branch != "$default_branch" ||
            $attr != checks.* || $host == public-cache ]]; then
            exit 0
          fi
          exec publish-nixos-release "$host" "$out" "$revision" ${releaseDir}
        '';
      };

      # The allowlisted packages (packages.public-cache) go to the public R2
      # cache through the local niks3 server, pinned so its GC keeps them.
      publishPackages = pkgs.writeShellApplication {
        name = "nixbot-publish-packages";
        runtimeInputs = [ config.services.niks3.package ];
        text = ''
          attr=$1 project=$2 branch=$3 default_branch=$4 pr=$5 out=$6
          if [[ $project != keyruu.de/shinyflakes || -n $pr || $branch != "$default_branch" || ''${attr##*.} != public-cache ]]; then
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
        # ci-bot.keyruu.de knot key, shared with shinyflakes-update
        ciBotKnotKey = { };
      };

      services.nixbot = {
        enable = true;
        inherit domain;
        inherit (my) port;
        # the registry's nginx vhost terminates TLS in front of the TCP port
        useHTTPS = true;
        nginx.enable = false;

        # The nixbot input carries open upstream PRs as tack patches
        # (.tack/pins.toml), so the package needs no overrides here.
        packages.nix-eval-jobs = nixEvalJobs;
        evalCommand = [
          (lib.getExe nixEvalJobs)
          "--cache-dir"
          ietsCache
        ];
        evalWritablePaths = [ ietsCache ];
        # iets never applies a flake's nixConfig and warns about the option;
        # glass's nix.conf has the substituters
        acceptFlakeConfig = false;

        database.createLocally = true;
        buildSystems = [ "x86_64-linux" ];
        evalSystems = [ "x86_64-linux" ];
        # glass also runs every other service
        evalConcurrency = 1;
        evalWorkerCount = 1;
        evalMaxMemorySize = 4096;
        # a build can use 4 of the 8 cores
        buildConcurrency = 2;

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
        # The knot UI (packages/knot-ui) routes by repo DID in the hash.
        webLinks."tangled/keyruu.de/shinyflakes" =
          let
            did = "did:plc:lk54ifbmmdfkz6tyr7khjwqe";
          in
          {
            branch = "https://${knot.hostname}/#/r/${did}/{branch}";
            commit = "https://${knot.hostname}/#/c/${did}/{rev}";
          };

        # Comin releases: after a host toplevel builds on main, the publisher
        # roots nixbot's out path and replaces the host's manifest when it
        # changed and the revision is not older than the live one.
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
            # Both also run for hosts main didn't build itself: built by an
            # update branch or a manual deploy first, or a merge or revert
            # that reuses an earlier build. Both skip when nothing changed.
            {
              name = "publish-release";
              command = [ (lib.getExe publish) ] ++ buildProps ++ map prop [ "out_path" "revision" ];
              runOnSkipped = true;
            }
            {
              name = "publish-packages";
              command = [ (lib.getExe publishPackages) ] ++ buildProps ++ [ (prop "out_path") ];
              runOnSkipped = true;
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
          # nixbot roots what it builds in --gc-roots-dir itself
          IETS_CONFIG = "build-gc-root = false";
        };
        serviceConfig = {
          SupplementaryGroups = [ "nixos-releases" ];
          ReadWritePaths = [ releaseDir ];
          LoadCredential = [
            # ci-bot's knot key, for clones and submodules
            "knot-key:${config.sops.secrets.ciBotKnotKey.path}"
            # niks3's upload token, for publish-packages
            "niks3-token:${config.sops.secrets.niks3ApiToken.path}"
          ];
          # niks3 would attach local build logs to the public cache; nixbot
          # streams build output itself and never reads them
          InaccessiblePaths = [ "-/nix/var/log/nix/drvs" ];
          CacheDirectory = baseNameOf ietsCache;
          CacheDirectoryMode = "0700";
          # Backstop above nixbot's own cap per evaluation, which is
          # evalMaxMemorySize * (evalWorkerCount + 1) = 8 GiB. Evaluations
          # that took 10 GB have stalled glass.
          MemoryMax = "10G";
          MemorySwapMax = "4G";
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
