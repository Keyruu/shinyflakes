{ ... }:
{
  den.aspects.workstation.tailnet-client.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.services) tailscale;
      serverURL = "https://headscale.peeraten.net";
      daemonConfig = pkgs.writeText "tailscaled.json" (
        builtins.toJSON {
          version = "alpha0";
          inherit serverURL;
          # The default lock would block the tray and NixOS's tailscaled-set unit.
          locked = false;
        }
      );
    in
    {
      services.tailscale = {
        enable = true;
        useRoutingFeatures = "client";
        extraDaemonFlags = [ "--config=${daemonConfig}" ];
        extraSetFlags = [
          "--accept-routes"
          "--accept-dns"
        ];
      };

      # OIDC needs a browser once; tailscaled persists the login across boots.
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "tailnet-login" ''
          exec ${tailscale.package}/bin/tailscale up --login-server=${serverURL} ${lib.escapeShellArgs tailscale.extraSetFlags}
        '')
      ];
      networking.firewall.interfaces.${tailscale.interfaceName}.allowedTCPPorts =
        config.services.openssh.ports;
    };
}
