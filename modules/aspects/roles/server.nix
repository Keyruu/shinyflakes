{ den, inputs, ... }:
{
  den.aspects.roles.server = {
    role = "server";
    includes = [
      den.aspects.core.default

      den.aspects.server.comin
      den.aspects.server.cert
      den.aspects.server.beszel-agent
      den.aspects.server.headless
      den.aspects.server.ssh-access

      den.aspects.options.backup
      den.aspects.options.cloudflare
      den.aspects.options.mesh
      den.aspects.options.monitoring
      den.aspects.options.my.services
      den.aspects.options.my.stack
    ];
    nixos = {
      imports = [
        inputs.sops-nix.nixosModules.sops
      ];

      sops = {
        defaultSopsFile = ../../../secrets.yaml;
        age = {
          keyFile = "/var/lib/sops-nix/key.txt";
          # Otherwise sops-nix also imports the host's Ed25519 SSH key.
          sshKeyPaths = [ ];
        };
      };
    };
  };
}
