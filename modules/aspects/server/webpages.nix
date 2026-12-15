{ ... }:
{
  den.aspects.server.webpages = {
    nixos = { inputs', self', ... }: {
      services.caddy.virtualHosts = {
        "shinyflakes.keyruu.de".extraConfig = ''
          import coraza-waf
          import cloudflare-only

          header {
            -Last-Modified
            Cache-Control "no-store"
          }
          encode
          root ${self'.packages.service-map}
          file_server
        '';
        "keyruu.de" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only

            header {
              -Last-Modified
            }
            encode
            root ${inputs'.homepage.packages.default}
            file_server {
              etag_file_extensions .etag
            }
          '';
        };
        "buymeaspezi.com" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only

            header {
              -Last-Modified
            }
            encode
            root ${inputs'.buymeaspezi.packages.default}
            file_server {
              etag_file_extensions .etag
            }
          '';
        };
      };
    };
  };
}
