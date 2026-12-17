# frp tunnel — exposes services running on shard (behind Hetzner's NAT)
# via *.tunnel.peeraten.net wildcard DNS. ACME cert for the wildcard
# issued via Cloudflare DNS-01; caddy terminates TLS on the wildcard.
{ ... }:
{
  den.aspects.server.frp = {
    nixos = { config, pkgs, ... }: {
      sops.secrets.frpToken = {
        restartUnits = [ "frp-server.service" ];
        mode = "0444";
      };

      networking.firewall.interfaces.mesh0.allowedTCPPorts = [ 7000 ];
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 7001 ];
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="net", KERNEL=="tailscale0", TAG+="systemd", ENV{SYSTEMD_WANTS}+="frp-tailnet.socket"
      '';
      systemd.sockets.frp-tailnet = {
        # A switch won't emit a device-add event for an existing tailscale0.
        wantedBy = [ "multi-user.target" ];
        # BindToDevice waits for tailscaled's interface, too late for sockets.target.
        unitConfig.DefaultDependencies = false;
        after = [ "tailscaled.service" ];
        before = [ "shutdown.target" ];
        conflicts = [ "shutdown.target" ];
        socketConfig = {
          BindToDevice = "tailscale0";
          ListenStream = "7001";
        };
      };
      systemd.services.frp-tailnet.serviceConfig = {
        ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 10.67.0.1:7000";
        DynamicUser = true;
      };

      services.frp.instances.server = {
        enable = true;
        role = "server";
        settings = {
          bindAddr = "10.67.0.1";
          bindPort = 7000;
          proxyBindAddr = "127.0.0.1";
          vhostHTTPPort = 8023;
          subDomainHost = "tunnel.peeraten.net";
          auth.method = "token";
          auth.tokenSource = {
            type = "file";
            file.path = config.sops.secrets.frpToken.path;
          };
          log.to = "console";
          log.level = "info";
        };
      };

      security.acme.certs."tunnel.peeraten.net" = {
        group = "caddy";
        extraDomainNames = [ "*.tunnel.peeraten.net" ];
        dnsProvider = "cloudflare";
        environmentFile = config.sops.secrets.cloudflare.path;
      };

      services.caddy.virtualHosts."*.tunnel.peeraten.net" = {
        extraConfig = ''
          tls ${config.security.acme.certs."tunnel.peeraten.net".directory}/fullchain.pem ${
            config.security.acme.certs."tunnel.peeraten.net".directory
          }/key.pem
          reverse_proxy http://127.0.0.1:8023
        '';
      };
    };
  };
}
