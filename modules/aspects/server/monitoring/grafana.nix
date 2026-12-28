{ inputs, ... }:
{
  den.aspects.server.grafana = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        my = config.services.my.grafana;
        smallPkgs = import inputs.nixpkgs-small { inherit (pkgs.stdenv.hostPlatform) system; };
      in
      {
        users = {
          groups.grafana = { };
          users.grafana = {
            isSystemUser = true;
            group = "grafana";
          };
        };

        sops.secrets = {
          grafanaSecretKey = {
            owner = "grafana";
            group = "grafana";
          };
          grafanaClientSecret = {
            owner = "grafana";
            group = "grafana";
            restartUnits = [ "grafana.service" ];
          };
        };

        services.my.grafana = {
          title = "Grafana";
          description = "Explore metrics and logs from all hosts.";
          domain = "monitoring.lab.keyruu.de";
          port = 3010;
          monitor.healthPath = "/api/health";
          oidc = {
            enable = true;
            redirectUris = [ "https://${my.domain}/login/generic_oauth" ];
            scopes = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
            requirePkce = true;
          };
        };

        environment.etc = {
          "grafana/dashboards" = {
            source = ./dashboards;
            user = "grafana";
            group = "grafana";
          };

          "grafana/home.json".text = builtins.toJSON {
            title = "Home";
            uid = "home";
            editable = false;
            hideControls = false;
            panels = [
              {
                id = 1;
                type = "dashlist";
                title = "Dashboards";
                gridPos = {
                  h = 20;
                  w = 24;
                  x = 0;
                  y = 0;
                };
                options = {
                  showSearch = true;
                  showStarred = false;
                  showRecentlyViewed = false;
                  showHeadings = true;
                  maxItems = 100;
                  query = "";
                  tags = [ ];
                };
              }
            ];
          };
        };

        services.grafana = {
          enable = true;
          package = smallPkgs.grafana;

          settings = {
            server = {
              http_addr = "127.0.0.1";
              http_port = my.port;
              root_url = "https://${my.domain}/";
            };

            # The password form stays as a way in while Pocket ID is down.
            "auth.generic_oauth" = {
              enabled = true;
              name = "Pocket ID";
              client_id = my.oidc.clientId;
              client_secret = "$__file{${config.sops.secrets.grafanaClientSecret.path}}";
              scopes = lib.concatStringsSep " " my.oidc.scopes;
              auth_url = "https://id.peeraten.net/authorize";
              token_url = "https://id.peeraten.net/api/oidc/token";
              api_url = "https://id.peeraten.net/api/oidc/userinfo";
              use_pkce = my.oidc.requirePkce;
              login_attribute_path = "preferred_username";
              role_attribute_path = "contains(groups[*], 'admin') && 'Admin' || 'Viewer'";
            };

            analytics = {
              reporting_enabled = false;
              feedback_links_enabled = false;
            };
            panels.disable_sanitize_html = true;

            alerting.enabled = false;
            unified_alerting.enabled = false;
            navigation = {
              app_standalone_pages = false;
            };
            explore.enabled = false;

            dashboards = {
              default_home_dashboard_path = "/etc/grafana/home.json";
            };

            feature_toggles = {
              provisioning = true;
              kubernetesDashboards = true;
            };

            security.secret_key = "$__file{${config.sops.secrets.grafanaSecretKey.path}}";
          };

          provision = {
            enable = true;
            dashboards.settings.providers = [
              {
                # Up to 10s, Grafana waits for file events instead of rescanning
                # and misses the /etc symlink swap of a deploy.
                updateIntervalSeconds = 30;
                options.path = "/etc/grafana/dashboards";
              }
            ];
            datasources.settings.datasources = [
              {
                name = "Prometheus";
                type = "prometheus";
                access = "proxy";
                url = "http://127.0.0.1:${toString config.services.prometheus.port}/prometheus";
              }
              {
                name = "Loki";
                type = "loki";
                access = "proxy";
                url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}";
              }
            ];
          };
        };
      };
  };
}
