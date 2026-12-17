{
  den.aspects.shard.nixos = {
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 9090 ];
    services.my.cockpit = {
      domain = "shard.keyruu.de";
      origins = [
        "http://10.67.0.1:9090"
        "ws://10.67.0.1:9090"
        "http://shard.cove.peeraten.net:9090"
        "ws://shard.cove.peeraten.net:9090"
      ];
      monitor.enable = false;
    };
  };
}
