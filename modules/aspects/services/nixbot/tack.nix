{ inputs, ... }:
{
  # Mitchell's tack: a spindle that hands Tangled pipelines to a Buildkite
  # API, here nixbot's (./nixbot.nix). Not manic-systems/tack, the pin tool.
  den.aspects.services.nixbot.nixos =
    { config, inputs', ... }:
    let
      my = config.services.my.tangled-tack;
      nixbot = config.services.my.nixbot;
      domain = "tack.keyruu.de";
    in
    {
      imports = [ inputs.tangled-tack.nixosModules.default ];

      sops.secrets.tackKey = { };

      sops.templates."tack.env" = {
        restartUnits = [ "tack.service" ];
        content = ''
          TACK_BUILDKITE_TOKEN=${config.sops.placeholder.nixbotTackApiToken}
          TACK_BUILDKITE_WEBHOOK_SECRET=${config.sops.placeholder.nixbotTackWebhookSecret}
        '';
      };

      services.tangled.tack = {
        enable = true;
        # Tack has no API URL setting; its Buildkite base URL is a package
        # variable, and it appends /v2/organizations/... to it.
        package = inputs'.tangled-tack.packages.tack.overrideAttrs (old: {
          ldflags = (old.ldflags or [ ]) ++ [
            "-X go.mitchellh.com/tack/internal/buildkite.APIBase=http://127.0.0.1:${toString nixbot.port}/buildkite"
          ];
        });
        hostname = domain;
        # shard's caddy is the only public entry point and reaches this over the mesh
        listenAddr = "${config.services.mesh.ip}:${toString my.port}";
        ownerDid = "did:plc:tslldt2xzl33vemmc7ikjtz7";
        contactEmail = "me@keyruu.de";
        # optional did:web key; DynamicUser cannot own a sops file, so hand it
        # over as a credential
        keyPath = "/run/credentials/tack.service/tack-key";
        environmentFile = config.sops.templates."tack.env".path;
        buildkite = {
          org = config.services.nixbot.tangled.organization;
          webhookMode = "signature";
        };
        extraServiceConfig.LoadCredential = [ "tack-key:${config.sops.secrets.tackKey.path}" ];
      };

      # Tack exits if the mesh address is missing, so wait for it at boot and
      # restart slowly enough that systemd doesn't give up.
      systemd.services.tack = {
        after = [ "wg-quick-${config.services.mesh.interface}.service" ];
        wants = [ "wg-quick-${config.services.mesh.interface}.service" ];
        serviceConfig.RestartSec = 5;
      };

      networking.firewall.allowedTCPPorts = [ my.port ];

      services.my.tangled-tack = {
        title = "Tangled tack";
        description = "Tangled spindle that hands pipelines to nixbot";
        port = 6556;
        inherit domain;
        monitor.healthPath = "/.well-known/did.json";
      };
    };
}
