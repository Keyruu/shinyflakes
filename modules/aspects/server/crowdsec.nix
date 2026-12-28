# CrowdSec on the public edge: reads Caddy and sshd logs, bans attackers, and
# pulls the community blocklist. Registering with the Central API also shares
# the IPs we ban and the scenario they triggered.
#
# Two bouncers enforce bans. Caddy checks the real client IP, which is the only
# place that works for Cloudflare-proxied sites. nftables covers everything that
# connects directly, like SSH.
#
# Unban with `cscli decisions delete --ip <ip>` over the mesh or tailnet, which
# the firewall never bans.
{ ... }:
{
  den.aspects.server.crowdsec = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.services.crowdsec;
        caddyLogDir = config.services.caddy.logDir;
        keyDir = "crowdsec-caddy";
        keyFile = "/var/lib/${keyDir}/api-key";
        vpnPorts = [
          config.networking.wg-quick.interfaces.${config.services.mesh.interface}.listenPort
          config.services.tailscale.port
        ];
        # Merged ahead of the module's drop rule in the same chain. A ban on our
        # home IP must not cut the tunnels we would use to lift it.
        neverBan = chain: ''
          chain ${chain} {
            type filter hook input priority filter; policy accept;
            iifname { "lo", "${config.services.mesh.interface}", "tailscale0" } accept
            udp dport { ${lib.concatMapStringsSep ", " toString vpnPorts} } accept
          }
        '';
      in
      {
        options.services.caddy.virtualHosts = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule (
              { config, ... }:
              {
                config = {
                  extraConfig = lib.mkBefore "crowdsec";
                  # Caddy defaults to 0600, which crowdsec can't read.
                  logFormat = lib.mkDefault ''
                    output file ${caddyLogDir}/access-${
                      lib.replaceStrings [ "/" " " ] [ "_" "_" ] config.hostName
                    }.log {
                      mode 0640
                    }
                  '';
                };
              }
            )
          );
        };

        config = {
          services.crowdsec = {
            enable = true;
            autoUpdateService = true;
            extraGroups = [ config.services.caddy.group ];
            readOnlyPaths = [ caddyLogDir ];
            hub.collections = [
              "crowdsecurity/linux"
              "crowdsecurity/caddy"
            ];
            hub.parsers = [ "crowdsecurity/whitelists" ];
            settings = {
              config.api.server = {
                # 8080 is gotify
                listen_uri = "127.0.0.1:8085";
                online_client.credentials_path = "/var/lib/crowdsec/data/online_api_credentials.yaml";
              };
              config.prometheus = {
                enabled = true;
                level = "full";
                listen_addr = "127.0.0.1";
                listen_port = 6060;
              };
              acquisitions = [
                {
                  source = "journalctl";
                  journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
                  labels.type = "syslog";
                }
                {
                  source = "file";
                  filenames = [ "${caddyLogDir}/access-*.log" ];
                  labels.type = "caddy";
                }
              ];
              # Log only: normal use of Jellyfin, Forgejo or CI pages requests many
              # distinct paths and can look like this.
              simulation = {
                simulation = false;
                exclusions = [
                  "crowdsecurity/http-crawl-non_statics"
                  "crowdsecurity/http-probing"
                ];
              };
              # The hub whitelist already covers RFC 1918, including the mesh.
              parsers.s02Enrich = [
                {
                  name = "shinyflakes/tailnet";
                  description = "Never ban tailnet clients";
                  whitelist = {
                    reason = "tailnet";
                    cidr = [
                      "100.64.0.0/10"
                      "fd7a:115c:a1e0::/48"
                    ];
                  };
                }
              ];
            };
          };

          services.crowdsec-firewall-bouncer.enable = true;
          networking.nftables.tables = {
            crowdsec.content = lib.mkBefore (neverBan "crowdsec-chain");
            crowdsec6.content = lib.mkBefore (neverBan "crowdsec6-chain");
          };

          services.caddy.extraConfig = ''
            http://:2019/crowdsec/metrics {
              bind ${config.services.mesh.ip}
              rewrite * /metrics
              reverse_proxy 127.0.0.1:${toString cfg.settings.config.prometheus.listen_port}
            }
          '';

          # Without `enable_hard_fails`, Caddy starts and serves while CrowdSec is
          # down, so none of this can take the sites offline.
          # `mkAfter` puts this `first` last, so bans are checked before the WAF.
          services.caddy.globalConfig = lib.mkAfter ''
            order crowdsec first
            crowdsec {
              api_url http://${cfg.settings.config.api.server.listen_uri}
              api_key {file.${keyFile}}
              ticker_interval 15s
              enable_caddy_metrics
            }
          '';

          systemd.services = {
            # Caddy rejects an empty key, so create it before and independently of
            # CrowdSec.
            crowdsec-caddy-key = {
              description = "Generate Caddy's CrowdSec API key";
              requiredBy = [ "caddy.service" ];
              before = [ "caddy.service" ];
              script = ''
                if [ ! -s ${keyFile} ]; then
                  umask 027
                  ${lib.getExe pkgs.openssl} rand -hex 32 > ${keyFile}.tmp
                  mv ${keyFile}.tmp ${keyFile}
                fi
              '';
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                Group = config.services.caddy.group;
                StateDirectory = keyDir;
                StateDirectoryMode = "0750";
              };
            };

            crowdsec-caddy-register = {
              description = "Register Caddy as a CrowdSec bouncer";
              wantedBy = [ "multi-user.target" ];
              wants = [ "crowdsec.service" ];
              requires = [ "crowdsec-caddy-key.service" ];
              after = [
                "crowdsec.service"
                "crowdsec-caddy-key.service"
                # both write to the same database
                "crowdsec-firewall-bouncer-register.service"
              ];
              path = [ cfg.package ];
              script = ''
                cscli bouncers delete caddy --ignore-missing
                cscli bouncers add caddy --key "$(< "$CREDENTIALS_DIRECTORY/api-key")" > /dev/null
              '';
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = cfg.user;
                Group = cfg.group;
                LoadCredential = "api-key:${keyFile}";
                Restart = "on-failure";
                RestartSec = 30;
              };
            };

            # The module runs these once, so a network blip on first boot would
            # leave CrowdSec without credentials until the next deploy.
            crowdsec-setup.serviceConfig = {
              Restart = "on-failure";
              RestartSec = 30;
            };
            crowdsec-firewall-bouncer-register = {
              # If the first attempt fails, so does the bouncer's start. Start it
              # once a retry succeeds.
              upholds = [ "crowdsec-firewall-bouncer.service" ];
              serviceConfig = {
                RemainAfterExit = true;
                Restart = "on-failure";
                RestartSec = 30;
              };
            };

            # Caddy fixes the mode of existing logs when it starts.
            crowdsec.after = [ "caddy.service" ];
          };
        };
      };

    scrape =
      { config, ... }:
      [
        {
          name = "crowdsec";
          metricsPath = "/crowdsec/metrics";
          interval = "15s";
          scrapePort = 2019;
          hostIp = config.services.mesh.ip;
          inherit (config.networking) hostName;
        }
      ];
  };
}
