{ ... }:
{
  den.aspects.server.prometheus =
    let
      hostIp = config: config.services.mesh.ip or null;
    in
    {
      nixos =
        {
          config,
          lib,
          pkgs,
          alerts,
          scrape,
          ...
        }:
        {
          services.prometheus = {
            enable = lib.mkDefault true;
            listenAddress = "127.0.0.1";
            port = 3020;
            webExternalUrl = "/prometheus/";
            checkConfig = true;
            # thanks join
            globalConfig.scrape_interval = "15s";

            exporters = {
              zfs = {
                enable = lib.mkDefault true;
                listenAddress = "127.0.0.1";
                port = 9134;
                pools = [ "main" ];
              };
              smartctl = {
                enable = lib.mkDefault true;
                port = 9633;
                listenAddress = "127.0.0.1";
              };
            };

            ruleFiles = [
              (pkgs.writeText "service-alerts.rules" (
                builtins.toJSON {
                  groups = lib.mapAttrsToList (name: rules: {
                    inherit name;
                    rules = map (a: {
                      alert = a.name;
                      inherit (a) expr for;
                      labels = { inherit (a) severity service; };
                      annotations = { inherit (a) summary description; };
                    }) rules;
                  }) (lib.groupBy (a: a.service) alerts);
                }
              ))
            ];

            scrapeConfigs =
              let
                grouped = lib.groupBy (e: e.name) scrape;
                # Exporters and containers on this host only listen on loopback.
                address = e: if e.hostIp == null || e.hostIp == hostIp config then "127.0.0.1" else e.hostIp;
              in
              lib.mapAttrsToList (name: entries: {
                job_name = name;
                metrics_path = (builtins.head entries).metricsPath;
                scrape_interval = (builtins.head entries).interval;
                static_configs = map (e: {
                  targets = [ "${address e}:${toString e.scrapePort}" ];
                  labels = {
                    host = e.hostName;
                    instance = "${e.hostName}:${toString e.scrapePort}";
                  };
                }) entries;
              }) grouped;
          };
        };

      alerts = [
        {
          service = "smartctl";
          name = "SmartHealthFailed";
          expr = "smartctl_device_smart_status == 0";
          for = "5m";
          severity = "emergency";
          summary = "SMART health check failed on {{ $labels.device }}";
          description = "{{ $labels.device }} on {{ $labels.host }} reports that it is failing. Replace it.";
        }
        {
          service = "smartctl";
          name = "SmartBadSectors";
          # The reallocated count never goes down, so only alert when it grows.
          expr = ''
            smartctl_device_attribute{attribute_name=~"Current_Pending_Sector|Offline_Uncorrectable",attribute_value_type="raw"} > 0
            or increase(smartctl_device_attribute{attribute_name=~"Reallocated_Sector_Ct|Reported_Uncorrect",attribute_value_type="raw"}[1d]) > 0
          '';
          for = "5m";
          severity = "critical";
          summary = "Bad sectors on {{ $labels.device }}";
          description = "{{ $labels.attribute_name }} on {{ $labels.device }} ({{ $labels.host }}): {{ $value }}";
        }
        {
          service = "smartctl";
          name = "SmartDataMissing";
          expr = "absent(smartctl_device_smart_status)";
          for = "30m";
          severity = "warning";
          summary = "No SMART data";
          description = "smartctl_exporter reports no drive health, so SMART failures would go unnoticed.";
        }
      ];

      # Emit scrape entries for the exporters we set up here. The quirk only
      # fires when this aspect is included, so no host without zfs/smartctl
      # sees these entries.
      scrape =
        { config, ... }:
        [
          {
            name = "prometheus";
            metricsPath = "/prometheus/metrics";
            interval = "15s";
            scrapePort = config.services.prometheus.port;
            hostIp = hostIp config;
            inherit (config.networking) hostName;
          }
          {
            name = "zfs";
            metricsPath = "/metrics";
            interval = "15s";
            scrapePort = config.services.prometheus.exporters.zfs.port;
            hostIp = hostIp config;
            inherit (config.networking) hostName;
          }
          {
            name = "smartctl";
            metricsPath = "/metrics";
            interval = "15s";
            scrapePort = config.services.prometheus.exporters.smartctl.port;
            hostIp = hostIp config;
            inherit (config.networking) hostName;
          }
        ];
    };
}
