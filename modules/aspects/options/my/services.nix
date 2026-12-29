{
  den,
  ...
}:
{
  den.aspects.options.my.services =
    let
      # `host.mesh.ip` (den entity record) is always null — the entity
      # record doesn't carry the NixOS-merged value. Read from the
      # emitting scope's merged config instead.
      hostIp = config: config.services.mesh.ip or null;
    in
    {
      includes = [ den.aspects.server.nginx-whitelist ];
      nixos =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          servicesWithPorts = lib.filterAttrs (_: svc: svc.port != null) config.services.my;
          portList = lib.mapAttrsToList (name: svc: {
            inherit name;
            inherit (svc) port;
          }) servicesWithPorts;

          groupedByPort = lib.groupBy (svc: toString svc.port) portList;
          duplicatePorts = lib.filterAttrs (_port: services: builtins.length services > 1) groupedByPort;

          formatDuplicates = lib.concatStringsSep "\n" (
            lib.mapAttrsToList (
              port: services: "  Port ${port}: ${lib.concatMapStringsSep ", " (s: s.name) services}"
            ) duplicatePorts
          );
        in
        {
          options.services.my = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    enable = lib.mkEnableOption "my service";
                    title = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                      description = "Display title used by Pocket ID's My Apps page.";
                    };
                    description = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                      description = "Human-readable service description.";
                    };
                    zfs = lib.mkOption {
                      type = lib.types.bool;
                      default = false;
                      description = "Whether this service depends on encrypted ZFS datasets. Wires up zfs-encrypted.target dependencies.";
                    };
                    port = lib.mkOption {
                      type = lib.types.nullOr lib.types.port;
                      default = null;
                    };
                    domain = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                      description = "Public domain name (e.g. \"karakeep.lab.keyruu.de\"). null for internal-only services.";
                    };
                    origins = lib.mkOption {
                      type = lib.types.nullOr (lib.types.listOf lib.types.str);
                      default = null;
                      description = ''
                        WebService Origins strings, joined with spaces and
                        written to `services.<name>.settings.WebService.Origins`.
                        Each entry is one origin the service should accept
                        (e.g. `"https://x.example"` or `"ws://x.example"`).

                        When `null`, consumers may derive their own default
                        from `domain` (e.g. https/wss URLs built from
                        `domain`). Set explicitly for
                        mesh-direct or other non-HTTPS deployments.
                      '';
                    };
                    topology = lib.mkOption {
                      type = lib.types.enum [
                        "internal"
                        "external"
                        "both"
                      ];
                      default = "external";
                      description = ''
                        Network topology this service is reachable from.
                          internal = LAN or tailnet identities with service-access
                          external = public via Cloudflare proxy, OIDC via Pocket ID
                          both     = both layers apply
                      '';
                    };
                    proxy = lib.mkOption {
                      type = lib.types.submodule {
                        options = {
                          enable = lib.mkEnableOption "proxy";
                          server = lib.mkOption {
                            type = lib.types.enum [
                              "nginx"
                              "caddy"
                            ];
                            default = "nginx";
                          };
                          # Opt-in to the `public-proxy` quirk on shard. Set
                          # this on a service whose internal proxy is nginx
                          # (`server = "nginx"`) but also needs public
                          # exposure via shard's caddy — the service's own
                          # nginx handles mesh-internal routing, shard's
                          # caddy sits in front for the public internet.
                          # Same-host caddy services (running on shard itself)
                          # leave this false; the inline caddy consumer
                          # below handles them.
                          public = lib.mkOption {
                            type = lib.types.bool;
                            default = false;
                            description = ''
                              Also expose this nginx-proxied service via
                              shard's caddy (public internet). Emits a
                              `public-proxy` quirk entry. Requires
                              `proxy.server = "nginx"`.
                            '';
                          };
                          cloudflareOnly = lib.mkOption {
                            type = lib.types.bool;
                            default = false;
                            description = "Reject traffic not originating from Cloudflare (caddy only).";
                          };
                          websocketPath = lib.mkOption {
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                            description = "WebSocket path on the public proxy that must upgrade before Coraza.";
                          };
                          waf = lib.mkOption {
                            type = lib.types.bool;
                            default = true;
                            description = "Import the coraza-waf snippet (caddy only). Off for services whose websocket or streaming paths the CRS breaks.";
                          };
                          cert = lib.mkOption {
                            type = lib.types.submodule {
                              options = {
                                provided = lib.mkOption {
                                  type = lib.types.bool;
                                  default = true;
                                };
                                host = lib.mkOption {
                                  type = lib.types.str;
                                  default = "lab.keyruu.de";
                                };
                              };
                            };
                            default = { };
                          };
                          whitelist = lib.mkOption {
                            type = lib.types.submodule {
                              options.enable = lib.mkOption {
                                type = lib.types.bool;
                                default = false;
                                description = "Restrict the nginx vhost to den.people with service-access for this service.";
                              };
                            };
                            default = { };
                          };
                        };
                      };
                      default = { };
                    };
                    backup = lib.mkOption {
                      type = lib.types.submodule {
                        options = {
                          enable = lib.mkEnableOption "enable backup";
                          paths = lib.mkOption { type = lib.types.listOf lib.types.str; };
                          systemd = lib.mkOption {
                            type = lib.types.submodule {
                              options = {
                                enable = lib.mkOption {
                                  type = lib.types.bool;
                                  default = true;
                                };
                                unit = lib.mkOption {
                                  type = lib.types.either lib.types.str (lib.types.listOf lib.types.str);
                                  default = name;
                                };
                              };
                            };
                            default = { };
                          };
                        };
                      };
                      default = { };
                    };

                    # Per-service slices consumed via the `service` quirk.
                    monitor = lib.mkOption {
                      type = lib.types.submodule {
                        options = {
                          enable = lib.mkOption {
                            type = lib.types.bool;
                            default = true;
                          };
                          url = lib.mkOption {
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                            description = "Override full URL (else built from domain + healthPath).";
                          };
                          healthPath = lib.mkOption {
                            type = lib.types.str;
                            default = "/";
                          };
                          interval = lib.mkOption {
                            type = lib.types.str;
                            default = "30s";
                          };
                          conditions = lib.mkOption {
                            type = lib.types.listOf lib.types.str;
                            default = [ "[STATUS] == 200" ];
                          };
                        };
                      };
                      default = { };
                    };
                    alerts = lib.mkOption {
                      type = lib.types.attrsOf (
                        lib.types.submodule {
                          options = {
                            expr = lib.mkOption { type = lib.types.str; };
                            for = lib.mkOption {
                              type = lib.types.str;
                              default = "5m";
                            };
                            severity = lib.mkOption {
                              type = lib.types.enum [
                                "warning"
                                "critical"
                                "emergency"
                              ];
                              default = "warning";
                              description = "Emergency alerts also go out by email and ignore the backup window there.";
                            };
                            summary = lib.mkOption { type = lib.types.str; };
                            description = lib.mkOption {
                              type = lib.types.str;
                              default = "";
                            };
                          };
                        }
                      );
                      default = { };
                      description = "Prometheus alerts for this service, by alert name.";
                    };
                    scrape = lib.mkOption {
                      type = lib.types.submodule {
                        options = {
                          enable = lib.mkOption {
                            type = lib.types.bool;
                            default = false;
                          };
                          port = lib.mkOption {
                            type = lib.types.nullOr lib.types.port;
                            default = null;
                            description = "Override port (else service.port).";
                          };
                          metricsPath = lib.mkOption {
                            type = lib.types.str;
                            default = "/metrics";
                          };
                          interval = lib.mkOption {
                            type = lib.types.str;
                            default = "15s";
                          };
                        };
                      };
                      default = { };
                    };
                    oidc = lib.mkOption {
                      type = lib.types.submodule {
                        options = {
                          enable = lib.mkOption {
                            type = lib.types.bool;
                            default = false;
                          };
                          clientId = lib.mkOption {
                            type = lib.types.str;
                            default = name;
                          };
                          allUsers = lib.mkEnableOption "granting every active managed user access to this client";
                          redirectUris = lib.mkOption {
                            type = lib.types.listOf lib.types.str;
                            default = [ ];
                            description = ''
                              Use complete redirect URIs, not paths. Examples:
                              "https://x.example/callback" or "app.scheme:///path".
                            '';
                          };
                          scopes = lib.mkOption {
                            type = lib.types.listOf lib.types.str;
                            default = [
                              "openid"
                              "email"
                              "profile"
                            ];
                          };
                          requirePkce = lib.mkOption {
                            type = lib.types.bool;
                            default = false;
                            description = "Whether to require PKCE on the Pocket ID client.";
                          };
                          pkceChallengeMethod = lib.mkOption {
                            type = lib.types.enum [
                              "S256"
                              "plain"
                            ];
                            default = "S256";
                          };
                          tokenEndpointAuthMethod = lib.mkOption {
                            type = lib.types.nullOr (
                              lib.types.enum [
                                "client_secret_basic"
                                "client_secret_post"
                                "none"
                              ]
                            );
                            default = null;
                          };
                        };
                      };
                      default = { };
                    };
                  };
                }
              )
            );
            default = { };
          };

          config = {
            assertions = [
              {
                assertion = duplicatePorts == { };
                message = ''
                  Duplicate ports found in services.my configuration!
                  The following ports are used by multiple services:
                  ${formatDuplicates}
                '';
              }
            ]
            ++ lib.concatLists (
              lib.mapAttrsToList (name: cfg: [
                {
                  assertion = cfg.proxy.enable -> cfg.port != null;
                  message = "services.my.${name}: proxy.enable requires port to be set.";
                }
                {
                  assertion = cfg.proxy.cloudflareOnly -> cfg.proxy.server == "caddy" || cfg.proxy.public;
                  message = "services.my.${name}: proxy.cloudflareOnly requires a local or public Caddy route.";
                }
                {
                  assertion = cfg.monitor.enable -> (cfg.domain != null || cfg.monitor.url != null);
                  message = "services.my.${name}: monitor.enable requires domain or monitor.url.";
                }
                {
                  assertion = cfg.scrape.enable -> (cfg.port != null || cfg.scrape.port != null);
                  message = "services.my.${name}: scrape.enable requires port or scrape.port.";
                }
                {
                  assertion = cfg.proxy.public -> cfg.proxy.server == "nginx";
                  message = "services.my.${name}: proxy.public requires proxy.server = \"nginx\" (caddy-proxied services are exposed via the inline caddy consumer; nginx-proxied services need shard's caddy in front).";
                }
                {
                  assertion = cfg.proxy.public -> cfg.port != null;
                  message = "services.my.${name}: proxy.public requires port.";
                }
                {
                  assertion = cfg.proxy.public -> cfg.domain != null;
                  message = "services.my.${name}: proxy.public requires domain.";
                }
                {
                  assertion = cfg.oidc.enable -> cfg.domain != null;
                  message = "services.my.${name}: oidc.enable requires domain.";
                }
                {
                  assertion = cfg.oidc.enable -> cfg.oidc.redirectUris != [ ];
                  message = "services.my.${name}: oidc.enable requires oidc.redirectUris to be non-empty.";
                }
              ]) config.services.my
            );
            security.acme.certs = lib.mkMerge (
              lib.mapAttrsToList (
                _name: serviceCfg:
                lib.mkIf (serviceCfg.proxy.enable && !serviceCfg.proxy.cert.provided) {
                  ${serviceCfg.proxy.cert.host} = {
                    dnsProvider = "cloudflare";
                    environmentFile = config.sops.secrets.cloudflare.path;
                  };
                }
              ) config.services.my
            );

            services.nginx.virtualHosts = lib.mkMerge (
              lib.mapAttrsToList (
                _name: serviceCfg:
                lib.mkIf (serviceCfg.proxy.enable && serviceCfg.proxy.server == "nginx" && serviceCfg.port != null)
                  {
                    ${serviceCfg.domain} = {
                      useACMEHost = serviceCfg.proxy.cert.host;
                      forceSSL = true;
                      locations."/" = {
                        proxyPass = "http://127.0.0.1:${toString serviceCfg.port}";
                        proxyWebsockets = true;
                      };
                    };
                  }
              ) config.services.my
            );

            services.caddy.virtualHosts = lib.mkMerge (
              lib.mapAttrsToList (
                _name: serviceCfg:
                lib.mkIf (serviceCfg.proxy.enable && serviceCfg.proxy.server == "caddy" && serviceCfg.port != null)
                  {
                    ${serviceCfg.domain} = {
                      extraConfig = ''
                        ${lib.optionalString serviceCfg.proxy.waf "import coraza-waf"}
                        ${lib.optionalString serviceCfg.proxy.cloudflareOnly "import cloudflare-only"}
                        reverse_proxy http://127.0.0.1:${toString serviceCfg.port}
                      '';
                    };
                  }
              ) config.services.my
            );

            services.restic.backupsWithDefaults = lib.mkMerge (
              lib.mapAttrsToList (
                name: cfg:
                let
                  unitStr =
                    if builtins.isList cfg.backup.systemd.unit then
                      lib.concatStringsSep " " cfg.backup.systemd.unit
                    else
                      cfg.backup.systemd.unit;
                in
                lib.mkIf cfg.backup.enable {
                  ${name} = {
                    inherit (cfg.backup) paths;
                    backupPrepareCommand = lib.optionalString cfg.backup.systemd.enable "${pkgs.systemd}/bin/systemctl stop ${unitStr}";
                    backupCleanupCommand = lib.optionalString cfg.backup.systemd.enable "${pkgs.systemd}/bin/systemctl start ${unitStr}";
                  };
                }
              ) config.services.my
            );
          };
        };

      # 5 quirk emitters — config thunks reading the host's services.my.
      # Each entry carries its own `enable` flag; pipes in services-collect.nix
      # filter out entries where enable is false. `hostIp` is the mesh IP of
      # this host, baked into every entry so cross-host consumers
      # (prometheus, public-proxy) can target the service without
      # re-deriving source context. null for LAN-only hosts.

      monitor =
        {
          lib,
          config,
          host,
          ...
        }:
        lib.mapAttrsToList (
          name: svc:
          svc.monitor
          // {
            inherit name;
            inherit (svc) domain;
            hostIp = hostIp config;
            fullUrl =
              if svc.monitor.url != null then
                svc.monitor.url
              else
                "https://${svc.domain}${svc.monitor.healthPath}";
          }
        ) (lib.filterAttrs (_: svc: svc.monitor.enable) config.services.my);

      scrape =
        {
          lib,
          config,
          host,
          ...
        }:
        lib.mapAttrsToList (
          name: svc:
          svc.scrape
          // {
            inherit name;
            inherit (svc) port;
            hostIp = hostIp config;
            inherit (config.networking) hostName;
            scrapePort = if svc.scrape.port != null then svc.scrape.port else svc.port;
          }
        ) (lib.filterAttrs (_: svc: svc.scrape.enable) config.services.my);

      alerts =
        { lib, config, ... }:
        lib.concatLists (
          lib.mapAttrsToList (
            service: svc: lib.mapAttrsToList (name: alert: alert // { inherit name service; }) svc.alerts
          ) config.services.my
        );

      public-proxy =
        {
          lib,
          config,
          host,
          ...
        }:
        # Emit only for nginx-proxied services that explicitly opt in via
        # `proxy.public = true`. These services run their own nginx (internal
        # routing on the service's host) AND need public exposure via shard's
        # caddy. Same-host caddy services (liwan, koito, anything else on
        # shard) are handled by the inline caddy consumer below and must
        # NOT set `proxy.public = true`.
        lib.mapAttrsToList
          (
            name: svc:
            svc.proxy
            // {
              inherit name;
              inherit (svc) domain port;
              hostIp = hostIp config;
            }
          )
          (
            lib.filterAttrs (
              _: svc: svc.proxy.enable && svc.proxy.server == "nginx" && svc.proxy.public
            ) config.services.my
          );

      oidc-config =
        {
          lib,
          config,
          host,
          ...
        }:
        lib.mapAttrsToList (
          name: svc:
          svc.oidc
          // {
            inherit name;
            inherit (svc) title description domain;
            hostIp = hostIp config;
          }
        ) (lib.filterAttrs (_: svc: svc.oidc.enable) config.services.my);
    };
}
