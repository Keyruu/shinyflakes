{ ... }:
{
  den.aspects.workstation.tailmux.nixos =
    {
      config,
      lib,
      pkgs,
      self',
      ...
    }:
    let
      port = lib.head config.services.openssh.ports;
      settings = pkgs.writeText "tailmux.json" (
        builtins.toJSON {
          # Unclaimed DNS answers bypass synthetic addresses and can collide with Dash0.
          pins."deploy-cache.lab.keyruu.de" = "private";
          tailnets = [
            {
              name = "private";
              state = "private";
              hostname = "powder";
              control_url = "https://headscale.peeraten.net";
              serve = [
                {
                  inherit port;
                  tcp = "127.0.0.1:${toString port}";
                }
              ];
            }
          ];
          tun = {
            enabled = true;
            only = true;
            # Keep CGNAT and its anti-spoof rules with Dash0. Tailmux synthesizes
            # addresses for private peers and skips the home route when on LAN.
            peer_routes = false;
            real_ips = false;
            no_dns = true;
          };
          updates.check = false;
        }
      );
    in
    {
      services.openssh.listenAddresses = [ { addr = "127.0.0.1"; } ];
      networking.networkmanager.unmanaged = [ "interface-name:tailmux0" ];

      systemd.services.tailmux = {
        description = "Private Headscale client alongside Dash0 Tailscale";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        path = [ pkgs.iproute2 ];
        serviceConfig = {
          ExecStart = "${lib.getExe self'.packages.tailmux} up -config ${settings} -state-dir /var/lib/tailmux";
          StateDirectory = "tailmux";
          StateDirectoryMode = "0700";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };

      # Headscale publishes a global resolver. Only route private zones to the
      # TUN's DNS address, never Dash0 or unrelated queries.
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="net", KERNEL=="tailmux0", TAG+="systemd", ENV{SYSTEMD_WANTS}+="tailmux-dns.service"
      '';
      systemd.services.tailmux-dns = {
        after = [
          "sys-subsystem-net-devices-tailmux0.device"
          "systemd-resolved.service"
        ];
        path = [ pkgs.systemd ];
        serviceConfig.Type = "oneshot";
        script = ''
          resolvectl default-route tailmux0 no
          resolvectl domain tailmux0 ~cove.peeraten.net ~lab.keyruu.de ~port.peeraten.net \
            ~files.keyruu.de ~hass.peeraten.net ~tv.peeraten.net ~nas.home \
            ~home.zimtix.de ~plex.zimtix.de ~nextcloud.zimtix.de ~gitea.zimtix.de
          resolvectl dns tailmux0 198.18.0.53
        '';
      };
    };
}
