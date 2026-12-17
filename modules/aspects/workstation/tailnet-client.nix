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
    in
    {
      services.tailscale = {
        enable = true;
        useRoutingFeatures = "client";
        extraSetFlags = [
          "--accept-routes"
          "--accept-dns"
        ];
      };

      # OIDC needs a browser once; tailscaled persists the login across boots.
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "tailnet-login" ''
          exec ${tailscale.package}/bin/tailscale up --login-server=https://headscale.peeraten.net ${lib.escapeShellArgs tailscale.extraSetFlags}
        '')
      ];
      networking.firewall.interfaces.${tailscale.interfaceName}.allowedTCPPorts =
        config.services.openssh.ports;
    };
}
