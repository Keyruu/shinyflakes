# shard's route to the tangled knot on glass. Split from proxy.nix because it
# serves a file from the knot-ui package (self').
{ ... }:
let
  glass = "10.67.0.2";
in
{
  den.aspects.server.proxy = {
    nixos =
      { self', ... }:
      {
        # Git pack uploads and LFS blobs trip the CRS body rules, and coraza
        # cannot handle the websocket upgrade, so no waf. The knot ratelimits
        # per visitor off caddy's forwarded client ip.
        #
        # The knot serves only its homepage at `/`, so the homepage's atproto
        # OAuth client metadata (the URL that is its client_id) comes from the
        # same package here; every other path goes to the knot.
        services.caddy.virtualHosts."knot.keyruu.de".extraConfig = ''
          import cloudflare-only
          handle /oauth-client-metadata.json {
            root * ${self'.packages.knot-ui}
            header Content-Type application/json
            header Cache-Control "public, max-age=300"
            file_server
          }
          handle {
            reverse_proxy http://${glass}:5556
          }
        '';

        # Old Forgejo host. Git clients follow the redirect to the same repo;
        # the knot has no web pages at repo paths, so the rest goes to `/`.
        services.caddy.virtualHosts."git.keyruu.de".extraConfig = ''
          @git path_regexp git ^/lucas/([^/]+/info/refs)$
          redir @git https://knot.keyruu.de/keyruu.de/{re.git.1}?{query} permanent
          redir https://knot.keyruu.de/ permanent
        '';
      };
  };
}
