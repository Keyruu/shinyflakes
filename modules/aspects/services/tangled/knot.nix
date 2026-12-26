{ inputs, ... }:
{
  den.aspects.services.tangled.knot = {
    nixos =
      { config, self', ... }:
      let
        my = config.services.my.tangled-knot;
        domain = "knot.keyruu.de";
      in
      {
        imports = [ inputs.tangled.nixosModules.knot-rs ];

        sops.secrets.knotMasterKey = { };

        # Clients on this host (nixbot, shinyflakes-update) pin the knot's SSH
        # host key, the public half of /var/lib/knot/ssh_host_key.
        programs.ssh.knownHosts.knot = {
          hostNames = [
            "[127.0.0.1]:2222"
            "[knot.lab.keyruu.de]:2222"
          ];
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJqN2UgbPuO3CPWYWEQFfv7AWWWMB84CKXKWBdnW+6l1";
        };

        # The knot unseals its signing keys with this one value; losing it
        # makes the sealed key store in /var/lib/knot unreadable.
        sops.templates."knot.env" = {
          owner = "knot";
          restartUnits = [ "knot-rs.service" ];
          content = ''
            KNOT_MASTER_KEY=${config.sops.placeholder.knotMasterKey}
          '';
        };

        services.tangled.knot-rs = {
          enable = true;
          environmentFile = config.sops.templates."knot.env".path;
          settings = {
            server = {
              hostname = domain;
              admins = [ "did:plc:tslldt2xzl33vemmc7ikjtz7" ];
              # shard's caddy is the only public entry point and reaches this
              # over the mesh; 5555 is karaoke on glass
              listen_addr = "${config.services.mesh.ip}:${toString my.port}";
              # Cloudflare cannot carry SSH and glass has no public address,
              # so SSH is LAN-only: knot.lab.keyruu.de resolves to glass for
              # home clients (blocky), and clone over
              # ssh://git@knot.lab.keyruu.de:2222/<did>/<repo>.
              ssh_listen_addr = "[::]:2222";
            };
            atproto.plc_directory = "https://plc.directory";
            # sha256 repos cannot receive a push from a sha1 host, and every
            # repo here is mirrored or imported from github/forgejo
            git.object_format = "sha1";
            lfs.store_path = "/var/lib/knot/lfs";
            contact.email = "me@keyruu.de";
            # Upstream defaults to Tangled's mirror for new private repos.
            sync.indexers = [ ];
            # Repo browser at / (packages/knot-ui): public repos anonymously,
            # plus private ones and collaborator management after atproto
            # OAuth sign-in. Its client metadata is served by shard's Caddy.
            homepage.path = "${self'.packages.knot-ui}/index.html";
            xrpc = {
              # shard's caddy is the only hop in front of the knot
              trusted_proxy_header = "x-forwarded-for";
              trusted_proxies = [ "10.67.0.1" ];
            };
          };
        };

        services.my.tangled-knot = {
          title = "Tangled knot";
          description = "Git repositories served over atproto";
          port = 5556;
          inherit domain;
          monitor.healthPath = "/xrpc/_health";
          backup = {
            enable = true;
            paths = [ "/var/lib/knot" ];
            systemd.unit = "knot-rs.service";
          };
        };
      };
  };
}
