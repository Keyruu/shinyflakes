{ config, lib, ... }:
{
  den.aspects.services.turn = {
    nixos = { config, ... }:
    let
      my = config.services.my.turn;
    in
    {
      sops.secrets.turnSecret = { };

      sops.templates."turnserver.conf" = {
        restartUnits = [ "turn.service" ];
        # coturn carries on with an anonymous relay if it cannot read this file.
        inherit (my.stack.user) uid gid;
        content = ''
          listening-port=3478
          tls-listening-port=5349
          realm=turn.peeraten.net
          use-auth-secret
          static-auth-secret=${config.sops.placeholder.turnSecret}
          min-port=49160
          max-port=49200
          no-multicast-peers
          no-tcp-relay
          user-quota=16
          cipher-list="ECDHE+AESGCM:ECDHE+CHACHA20:DHE+AESGCM:DHE+CHACHA20"
          fingerprint
          log-file=stdout
          # Keep relays out of the host, container, mesh and tailnet ranges. Don't
          # add a range starting at ::, coturn then rejects every IPv4 peer too.
          denied-peer-ip=0.0.0.0-0.255.255.255
          denied-peer-ip=10.0.0.0-10.255.255.255
          denied-peer-ip=100.64.0.0-100.127.255.255
          denied-peer-ip=127.0.0.0-127.255.255.255
          denied-peer-ip=169.254.0.0-169.254.255.255
          denied-peer-ip=172.16.0.0-172.31.255.255
          denied-peer-ip=192.0.0.0-192.0.0.255
          denied-peer-ip=192.168.0.0-192.168.255.255
          denied-peer-ip=198.18.0.0-198.19.255.255
          denied-peer-ip=240.0.0.0-255.255.255.255
          denied-peer-ip=::1
          denied-peer-ip=64:ff9b::-64:ff9b::ffff:ffff
          denied-peer-ip=2002::-2002:ffff:ffff:ffff:ffff:ffff:ffff:ffff
          denied-peer-ip=fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff
          denied-peer-ip=fe80::-febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff
        '';
      };

      networking.firewall.allowedUDPPorts = [ 3478 ];
      networking.firewall.allowedTCPPorts = [ 3478 5349 ];
      networking.firewall.allowedUDPPortRanges = [
        { from = 49160; to = 49200; }
      ];

      services.my.turn = {
        title = "TURN";
        description = "TURN/STUN server for Matrix voice/video calls";
        domain = "turn.peeraten.net";
        port = 3478;
        proxy.enable = false;
        # Nothing serves HTTPS on this domain.
        monitor = {
          url = "tcp://turn.peeraten.net:3478";
          conditions = [ "[CONNECTED] == true" ];
        };
        stack = {
          enable = true;
          user = {
            enable = true;
            # Not "turn": NixOS never changes the uid of an existing user.
            name = "coturn";
            group = "coturn";
            uid = 3478;
            gid = 3478;
          };
          network.enable = true;
          security = {
            enable = true;
            # Local estimates: about 20 MB and 30 threads on 16 cores.
            memoryLimit = "256m";
            pidsLimit = 128;
          };
          containers.turn = {
            containerConfig = {
              image = "docker.io/coturn/coturn:4.19";
              user = "${toString my.stack.user.uid}:${toString my.stack.user.gid}";
              # --use-auth-secret here makes an unreadable config fail closed. The
              # entrypoint evaluates $(...): both ends of a call may relay through
              # this container, so its own address has to stay reachable.
              exec = [
                "-c"
                "/etc/turnserver.conf"
                "--use-auth-secret"
                "--allowed-peer-ip=$(hostname -i)"
              ];
              publishPorts = [
                "3478:3478/udp"
                "3478:3478/tcp"
                "5349:5349/tcp"
                "49160-49200:49160-49200/udp"
              ];
              volumes = [
                "${config.sops.templates."turnserver.conf".path}:/etc/turnserver.conf:ro"
              ];
              networkAliases = [ "turn" ];
              # The binary has cap_net_bind_service=ep set, so exec fails with EPERM
              # if this is missing from the bounding set, even for high ports.
              addCapabilities = [ "NET_BIND_SERVICE" ];
              # Nothing needs to be written, including the image's turndb volume.
              readOnlyTmpfs = false;
              podmanArgs = [ "--image-volume=ignore" ];
            };
          };
        };
      };
    };
  };
}
