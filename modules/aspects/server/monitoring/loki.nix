{ ... }:
{
  den.aspects.server.loki =
    let
      hostIp = config: config.services.mesh.ip or null;
    in
    {
      nixos = { config, ... }: {
        networking.firewall.interfaces = {
          "eth0".allowedTCPPorts = [ config.services.loki.configuration.server.http_listen_port ];
          "${config.services.mesh.interface}".allowedTCPPorts = [
            config.services.loki.configuration.server.http_listen_port
          ];
        };

        services.loki = {
          enable = true;
          configuration = {
            server = {
              http_listen_address = "0.0.0.0";
              http_listen_port = 3030;
              # only Loki's own components use gRPC
              grpc_listen_address = "127.0.0.1";
            };
            auth_enabled = false;

            common = {
              replication_factor = 1;
              path_prefix = "/var/lib/loki";
              # Otherwise the query frontend advertises the first interface it finds
              # at startup, and queries hang once that address is gone.
              instance_addr = "127.0.0.1";
              ring.kvstore.store = "inmemory";
            };

            schema_config = {
              configs = [
                {
                  from = "2020-05-15";
                  store = "tsdb";
                  object_store = "filesystem";
                  schema = "v13";
                  index = {
                    prefix = "index_";
                    period = "24h";
                  };
                }
              ];
            };

            storage_config.filesystem.directory = "/var/lib/loki/chunks";

            limits_config = {
              retention_period = "30d";
              # Counting requests per client IP makes one series per IP.
              max_query_series = 50000;
            };
            compactor = {
              retention_enabled = true;
              delete_request_store = "filesystem";
            };

            analytics.reporting_enabled = false;
          };
        };
      };

      # Scraped on the host running loki (glass). The quirk only fires when
      # this aspect is included, so no host without loki sees the entry.
      scrape =
        { config, ... }:
        [
          {
            name = "loki";
            metricsPath = "/metrics";
            interval = "15s";
            scrapePort = config.services.loki.configuration.server.http_listen_port;
            hostIp = hostIp config;
            inherit (config.networking) hostName;
          }
        ];
    };
}
