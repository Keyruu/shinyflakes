{
  den,
  ...
}:
{
  den.hosts.x86_64-linux.shard.users.root.classes = [ ];

  den.aspects.shard = {
    nixos = { lib, ... }: {
      # Comin's cache copy must work without reserving iets' 4 GiB evaluator stack.
      iets.classic.enable = lib.mkForce false;
      services.mesh.ip = "10.67.0.1";
    };

    includes = [
      den.aspects.roles.server

      den.aspects.server.hetzner

      den.aspects.server.cert
      den.aspects.server.caddy

      den.aspects.server.mesh-server
      den.aspects.server.headscale

      den.aspects.server.pocket-id
      den.aspects.server.proxy
      den.aspects.server.public-proxy
      den.aspects.server.webpages
      den.aspects.server.frp
      den.aspects.server.edge-protection
      den.aspects.server.access-logs
      den.aspects.server.crowdsec
      den.aspects.server.monitoring-watchdog
      den.aspects.server.blog-redirects

      # Stacks running on shard.
      den.aspects.services.gotify
      den.aspects.services.liwan
      den.aspects.services.multi-scrobbler
      den.aspects.services.koito
      den.aspects.services.matrix
      den.aspects.services.livekit
      den.aspects.services.turn

      den.aspects.services.tranquil-pds
    ];
  };
}
