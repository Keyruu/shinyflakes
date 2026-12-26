{ den, ... }:
{
  den.aspects.server.nginx-whitelist.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      restricted = lib.filterAttrs (
        _: svc:
        svc.proxy.enable
        && svc.proxy.server == "nginx"
        && svc.port != null
        && (svc.proxy.whitelist.enable || svc.topology != "external")
      ) config.services.my;
      grants = lib.mapAttrs' (
        name: svc:
        lib.nameValuePair svc.domain (
          map (p: p.email) (lib.filter (p: lib.elem name p.service-access) (lib.attrValues den.people))
        )
      ) restricted;
      # Headscale assigns addresses dynamically. Check the authenticated login,
      # not an old peer IP or an identity header supplied by the browser.
      access = pkgs.writeText "tailnet-access.js" ''
        const grants = ${builtins.toJSON grants};
        async function check(r) {
          const identity = await r.subrequest('/_tailnet_identity');
          const allowed = grants[r.variables.server_name] || [];
          r.return(identity.status === 204 && allowed.includes(identity.headersOut['Tailscale-User']) ? 204 : 403);
        }
        export default { check };
      '';
    in
    lib.mkIf (restricted != { }) {
      services.tailscaleAuth.enable = true;
      users.users.${config.services.nginx.user}.extraGroups = [ config.services.tailscaleAuth.group ];
      services.nginx = {
        additionalModules = [ pkgs.nginxModules.njs ];
        commonHttpConfig = "js_import tailnet from ${access};";
        virtualHosts = lib.genAttrs (lib.attrNames grants) (_: {
          locations = {
            "/".extraConfig = ''
              satisfy any;
              allow 192.168.100.0/24;
              deny all;
              auth_request /_tailnet_access;
            '';
            "= /_tailnet_access".extraConfig = ''
              internal;
              js_content tailnet.check;
            '';
            # proxyPass (not extraConfig) so nixpkgs includes the recommended
            # proxy headers here; gixy rejects nested proxy_set_header that
            # silently drops the inherited ones.
            "= /_tailnet_identity".proxyPass = "http://unix:${config.services.tailscaleAuth.socketPath}";
            "= /_tailnet_identity".extraConfig = ''
              internal;
              proxy_pass_request_headers off;
              proxy_pass_request_body off;
              proxy_set_header Content-Length "";
              proxy_set_header Remote-Addr $remote_addr;
              proxy_set_header Remote-Port $remote_port;
            '';
          };
        });
      };
    };
}
