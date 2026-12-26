# Bespoke reverse-proxy routes for shard — coraza waf rules with custom
# directives on git.keyruu.de, geoblock + websocket splits on tv/hass,
# Gatus session checks on status.peeraten.net, and plain cloudflare-only
# reverse proxies for the rest.
#
# These routes are too custom for the public-proxy quirk consumer to
# generate (no data field for waf directives / geoblock). Simple routes
# (requests, etc.) also exist in this file to keep shard's
# public surface in one place — public-proxy quirk consumer would also
# generate them, both end up at the same vhost key (deep merge).
#

{ ... }:
let
  glass = "10.67.0.2";
  karaokeDomain = "einfachnextlevel.karaoke.keyruu.de";
in
{
  den.aspects.server.proxy = {
    nixos = {
      services.caddy.virtualHosts = {
        # simple cloudflare-only reverse proxies — duplicate of what
        # public-proxy quirk consumer would generate; deep-merge keeps
        # this vhost entry intact (the quirk entry has compatible fields).
        "requests.peeraten.net" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only
            reverse_proxy http://${glass}:5055
          '';
        };
        "calendar.peeraten.net" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only
            reverse_proxy http://${glass}:5232
          '';
        };
        "files.keyruu.de" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only
            reverse_proxy http://${glass}:3210
          '';
        };
        "${karaokeDomain}" = {
          extraConfig = ''
            import coraza-waf
            reverse_proxy http://${glass}:5555
          '';
        };

        "status.peeraten.net" = {
          extraConfig = ''
            route {
              import coraza-waf
              import cloudflare-only

              log_skip /authorization-code/callback

              # Gatus leaves badges, uptime and chart history public even with OIDC.
              # Validate sessions against the small, protected suites response.
              @statusData {
                path /api/* /metrics
                not path /api/v1/config
              }
              forward_auth @statusData http://${glass}:8044 {
                uri /api/v1/suites/statuses?
              }

              reverse_proxy http://${glass}:8044 {
                header_down Set-Cookie "^(.+)$" "$1; Secure; HttpOnly"
              }
            }
          '';
        };

        # forgejo with bespoke coraza waf directives — runner API + git
        # operations + gitea/forgejo API + issue content paths bypass
        # specific CRS rules that false-positive on those request shapes.
        "git.keyruu.de" = {
          extraConfig = ''
            coraza_waf {
              load_owasp_crs
              directives `
                SecRuleEngine On

                # turn off waf for the forgejo runner service as there are too many false positives
                SecRule REQUEST_URI "@beginsWith /api/actions/runner.v1.RunnerService/" \
                  "id:1000,\
                  phase:1,\
                  pass,\
                  nolog,\
                  ctl:ruleEngine=Off"

                # disable rules for Git operations (.git/ paths)
                SecRule REQUEST_URI "@rx \.git/" \
                  "id:1001,\
                  phase:1,\
                  pass,\
                  nolog,\
                  ctl:ruleRemoveById=930130,\
                  ctl:ruleRemoveById=920270,\
                  ctl:ruleRemoveById=920450,\
                  ctl:ruleRemoveById=921150,\
                  ctl:ruleRemoveById=942100,\
                  ctl:ruleRemoveById=942540"

                # disable rules for Gitea/Forgejo API (issues, PRs, markdown bodies from Renovate)
                SecRule REQUEST_URI "@beginsWith /api/v1/" \
                  "id:1002,\
                  phase:1,\
                  pass,\
                  nolog,\
                  ctl:ruleRemoveById=932140,\
                  ctl:ruleRemoveById=932230,\
                  ctl:ruleRemoveById=932235,\
                  ctl:ruleRemoveById=932250,\
                  ctl:ruleRemoveById=932260,\
                  ctl:ruleRemoveById=941160,\
                  ctl:ruleRemoveById=941180"

                # disable rules for issue content paths
                SecRule REQUEST_URI "@rx /.*/issues/.*/content" \
                  "id:1003,\
                  phase:1,\
                  pass,\
                  nolog,\
                  ctl:ruleRemoveById=932140,\
                  ctl:ruleRemoveById=932230,\
                  ctl:ruleRemoveById=932235,\
                  ctl:ruleRemoveById=932250,\
                  ctl:ruleRemoveById=932260,\
                  ctl:ruleRemoveById=941160,\
                  ctl:ruleRemoveById=941180"

                Include @coraza.conf-recommended
                Include @crs-setup.conf.example
                Include @owasp_crs/*.conf

                SecRuleRemoveById 949110
                SecRuleRemoveById 932370
                SecRuleRemoveById 911100
                SecRuleRemoveById 920420
                SecRuleRemoveById 200002
                SecRuleRemoveById 200003
              `
            }
            import cloudflare-only
            reverse_proxy http://${glass}:3004 {
              header_up X-Real-Ip {remote_host}
            }
          '';
        };

        # tangled knot: see proxy-knot.nix, which needs the knot-ui package

        # tack: the spindle nixbot builds Tangled pipelines through. Knots
        # fetch its did.json before each push delivery; no redirects allowed.
        "tack.keyruu.de" = {
          extraConfig = ''
            import cloudflare-only
            reverse_proxy http://${glass}:6556 {
              flush_interval -1
            }
          '';
        };

        # nixbot: CI for the knot, readable without login. Build logs stream
        # over SSE, so caddy must not buffer them.
        "nixbot.keyruu.de" = {
          extraConfig = ''
            import cloudflare-only
            reverse_proxy http://${glass}:8790 {
              flush_interval -1
            }
          '';
        };

        # geoblock instead of cloudflare-only: streams must not go through CF.
        # WAF only on API routes — streaming/image/download paths bypass it
        # (CRS false-positives on segment/range requests + CPU per stream),
        # /socket bypasses bc coraza can't handle the websocket upgrade
        "tv.peeraten.net" = {
          extraConfig = ''
            import geoblock-de
            handle @geo-allowed {
              @bulk path_regexp (?i)^/(emby/)?(videos|audio|items/[^/]+/(download|images)|socket)
              handle @bulk {
                reverse_proxy http://${glass}:8096
              }
              handle {
                import coraza-waf
                reverse_proxy http://${glass}:8096
              }
            }
            handle {
              respond 403
            }
          '';
        };

        # websocket path is split out bc coraza can't handle the upgrade
        "hass.peeraten.net" = {
          extraConfig = ''
            import geoblock-de
            handle @geo-allowed {
              import websocket /api/websocket http://${glass}:8123

              handle {
                import coraza-waf
                import cloudflare-only
                reverse_proxy http://${glass}:8123 {
                  header_up X-Forwarded-For {http.request.header.CF-Connecting-IP}
                }
              }
            }
            handle {
              respond 403
            }
          '';
        };

        # music assistant: the UI gets nearly everything over the /ws
        # websocket and audio streams benefit from no buffering, so no waf
        # (coraza breaks upgrades) and flush_interval -1. Only port 8095 is
        # proxied — streams come from MA's separate 8097 stream server, which
        # stays LAN-side.
        "music.peeraten.net" = {
          extraConfig = ''
            import cloudflare-only
            reverse_proxy http://${glass}:8095 {
              flush_interval -1
            }
          '';
        };
      };
    };
  };
}
