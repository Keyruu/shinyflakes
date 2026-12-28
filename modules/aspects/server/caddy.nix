{ ... }:
{
  den.aspects.server.caddy = {
    nixos =
      {
        config,
        self',
        lib,
        ...
      }:
      let
        # The engine mode must come after coraza.conf-recommended, which sets
        # DetectionOnly. 949110 is the CRS rule that denies a request, so
        # removing it turns blocking off.
        wafSnippet = name: engine: ''
          (${name}) {
            coraza_waf {
              load_owasp_crs
              directives `
                Include @coraza.conf-recommended
                SecRuleEngine ${engine}
                # Inspect the first 1 MiB of a body and let the rest through.
                SecRequestBodyLimit 1048576
                SecRequestBodyLimitAction ProcessPartial
                # Batched scrobbles have more fields than the default allows.
                SecArgumentsLimit 10000
                # Scanning binary uploads takes about a second of CPU per MB.
                SecRule REQUEST_HEADERS:Content-Type "!@rx (?i)^(?:$|text/|multipart/|application/(?:[a-z0-9.+-]*(?:json|xml)|x-www-form-urlencoded))" "id:1000,phase:1,pass,nolog,ctl:requestBodyAccess=Off"
                # Buffering responses breaks streaming and blocks pages about errors.
                SecResponseBodyAccess Off

                Include @crs-setup.conf.example
                Include @owasp_crs/*.conf

                SecRuleRemoveById 932370
                SecRuleRemoveById 911100
                SecRuleRemoveById 920420
                SecRuleRemoveById 200002
                SecRuleRemoveById 200003
              `
            }
          }
        '';
      in
      {
        # Every vhost gets these; `?` keeps a value the app already sends.
        options.services.caddy.virtualHosts = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              config.extraConfig = lib.mkBefore "import security-headers";
            }
          );
        };

        config = {
          networking.firewall = {
            allowedTCPPorts = [
              80
              443
            ];
            interfaces."${config.services.mesh.interface}".allowedTCPPorts = [
              2019
            ];
          };
          security.acme = {
            acceptTerms = true;
            defaults.email = "me@keyruu.de";
          };

          services.logrotate.settings.caddy = {
            files = "/var/log/caddy/*.log";
            frequency = "daily";
            rotate = 3;
            maxsize = "50M";
            compress = true;
            copytruncate = true;
            su = "caddy caddy";
          };

          services.caddy = {
            enable = true;
            package = self'.packages.caddy;

            logDir = "/var/log/caddy";

            globalConfig = ''
              # The admin API has no auth and can rewrite the whole config.
              admin unix//run/caddy/admin.sock
              # The last `first` wins: error, then rate_limit, then coraza_waf.
              order coraza_waf first
              order rate_limit first
              order error first
              servers {
                metrics
                trusted_proxies static ${lib.concatStringsSep " " config.cloudflare.ips.all}
                trusted_proxies_strict
                client_ip_headers Cf-Connecting-Ip X-Forwarded-For
              }
            '';

            extraConfig = ''
              http://:2019 {
                bind ${config.services.mesh.ip}
                metrics
              }

              (security-headers) {
                header {
                  ?Strict-Transport-Security "max-age=31536000"
                  ?X-Content-Type-Options nosniff
                  -Server
                }
              }

              # `error`, not `respond`: respond is sorted after handle and redir,
              # so sites using those would skip the check.
              (cloudflare-only) {
                @not-cloudflare {
                  not remote_ip ${lib.concatStringsSep " " config.cloudflare.ips.all}
                }
                error @not-cloudflare 403
              }

              (login-ratelimit) {
                @login {
                  method POST
                  path {args[:]}
                }
                rate_limit @login {
                  zone login {
                    key {client_ip}
                    events 10
                    window 1m
                  }
                }
              }

              ${wafSnippet "coraza-waf" "On"}
              # Logs what it would block. For apps whose content looks like attacks.
              ${wafSnippet "coraza-waf-detect" "DetectionOnly"}

              (websocket) {
                handle {args[0]} {
                  @websockets {
                    header_regexp Connection Upgrade
                    header        Upgrade websocket
                  }
                  reverse_proxy @websockets {args[1]}
                }
              }
            '';
          };

          systemd.services.caddy.serviceConfig = {
            RuntimeDirectory = "caddy";
            RuntimeDirectoryMode = "0700";
            ProtectSystem = lib.mkForce "strict";
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            RestrictNamespaces = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
          };
        };
      };
    scrape =
      { config, ... }:
      if config.services.monitoring.metrics.enable then
        [
          {
            name = "caddy";
            metricsPath = "/metrics";
            interval = "15s";
            scrapePort = "2019";
            hostIp = config.services.mesh.ip;
            inherit (config.networking) hostName;
          }
        ]
      else
        [ ];
  };
}
