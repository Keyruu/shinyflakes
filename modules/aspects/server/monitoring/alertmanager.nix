{ den, ... }:
{
  den.aspects.server.alertmanager = {
    nixos = { config, ... }: {
      sops = {
        secrets.alertmanagerGotifyToken = { };

        templates."alertmanager-gotify.env" = {
          restartUnits = [ "alertmanager-gotify-bridge.service" ];
          content = ''
            GOTIFY_TOKEN=${config.sops.placeholder.alertmanagerGotifyToken}
          '';
        };
      };

      users.groups.alertmanager = { };
      users.users.alertmanager = {
        isSystemUser = true;
        group = "alertmanager";
        extraGroups = [ "smtp" ];
      };

      services.prometheus = {
        alertmanagerGotify = {
          enable = true;
          port = 3024;
          debug = true;
          bindAddress = "127.0.0.1";
          messageAnnotation = "description";
          titleAnnotation = "summary";
          extendedDetails = true;
          environmentFile = config.sops.templates."alertmanager-gotify.env".path;
          gotifyEndpoint = {
            host = "notify.keyruu.de";
            port = 443;
            tls = true;
          };
          metrics.username = "lucas";
        };
        alertmanager = {
          enable = true;
          port = 3023;
          checkConfig = true;
          configuration = {
            global = {
              smtp_smarthost = "smtp.resend.com:587";
              smtp_from = "alertmanager@lab.keyruu.de";
              smtp_auth_username = "resend";
              smtp_auth_password_file = config.sops.secrets.resendApiKey.path;
            };

            route = {
              group_by = [ "alertname" ];
              group_wait = "30s";
              group_interval = "5m";
              repeat_interval = "3h";
              receiver = "me";
              routes = [
                # Gotify runs on shard, so critical alerts also go out by email.
                {
                  matchers = [ ''severity="critical"'' ];
                  receiver = "email";
                  repeat_interval = "24h";
                  continue = true;
                }
                { receiver = "me"; }
              ];
            };

            receivers = [
              {
                name = "me";
                webhook_configs = [
                  {
                    send_resolved = true;
                    url = "http://127.0.0.1:${toString config.services.prometheus.alertmanagerGotify.port}${config.services.prometheus.alertmanagerGotify.webhookPath}";
                  }
                ];
              }
              {
                name = "email";
                email_configs = [
                  {
                    to = den.people.lucas.email;
                    send_resolved = true;
                  }
                ];
              }
            ];
          };
        };

        alertmanagers = [
          {
            scheme = "http";
            static_configs = [
              {
                targets = [ "127.0.0.1:${toString config.services.prometheus.alertmanager.port}" ];
              }
            ];
          }
        ];

        rules = [
          # yaml
          ''
            groups:
              - name: alertmanager
                rules:
                  - alert: InstanceDown
                    expr: up == 0
                    for: 1m
                    labels:
                      severity: critical
                    annotations:
                      summary: "Instance {{ $labels.instance }} down"
                      description: "{{ $labels.instance }} of job {{ $labels.job }} has been down for more than 1 minute."
                  - alert: HostOutOfDiskSpace
                    expr: ((node_filesystem_avail_bytes * 100) / node_filesystem_size_bytes < 10 and ON (instance, device, mountpoint) node_filesystem_readonly == 0) * on(instance) group_left (nodename) node_uname_info{nodename=~".+"}
                    for: 2m
                    labels:
                      severity: critical
                    annotations:
                      summary: Host out of disk space (instance {{ $labels.instance }})
                      description: "Disk is almost full (< 10% left)\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostOutOfMemory
                    expr: (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100 < 10) * on(instance) group_left (nodename) node_uname_info{nodename=~".+"}
                    for: 2m
                    labels:
                      severity: critical
                    annotations:
                      summary: Host out of memory (instance {{ $labels.instance }})
                      description: "Node memory is filling up (< 10% left)\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostSystemdServiceCrashed
                    expr: (node_systemd_unit_state{state="failed",name!="user@0.service"} == 1) * on(instance) group_left (nodename) node_uname_info{nodename=~".+"}
                    for: 1m
                    labels:
                      severity: warning
                    annotations:
                      summary: Host systemd service crashed (instance {{ $labels.instance }})
                      description: "systemd service crashed\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: BlackboxProbeFailed
                    expr: probe_success == 0
                    for: 0m
                    labels:
                      severity: critical
                    annotations:
                      summary: Blackbox probe failed (instance {{ $labels.instance }})
                      description: "Probe failed\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: CominSuspendedForTooLong
                    expr: comin_is_suspended == 1
                    for: 60m
                    labels:
                      severity: critical
                    annotations:
                      summary: Comin has been suspended on {{ $labels.hostname }} for 1 hour
                      description: "Comin suspended for too long\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostDiskFillingUp
                    expr: |
                      predict_linear(node_filesystem_avail_bytes{fstype=~"ext4|xfs|btrfs|zfs",mountpoint!="/nix/store"}[2d], 3 * 86400) < 0
                      and node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.3
                    for: 1h
                    labels:
                      severity: warning
                    annotations:
                      summary: "{{ $labels.mountpoint }} is filling up (instance {{ $labels.instance }})"
                      description: "At the rate of the last 2 days, {{ $labels.mountpoint }} is full within 3 days."
                  - alert: RebootPending
                    # Comin's flag drops to 0 when comin restarts, so `for: 2d` would
                    # keep resetting. Compare with 2 days ago and rule out a reboot since.
                    expr: |
                      label_replace(
                        comin_need_to_reboot == 1
                        and max_over_time(comin_need_to_reboot[6h] offset 2d) == 1,
                        "host", "$1", "instance", "(.*):.*"
                      )
                      and on(host) label_replace(
                        time() - node_boot_time_seconds > 54 * 3600,
                        "host", "$1", "instance", "(.*):.*"
                      )
                    for: 5m
                    labels:
                      severity: warning
                    annotations:
                      summary: "Reboot pending on {{ $labels.instance }}"
                      description: "{{ $labels.instance }} has needed a reboot for more than 2 days."
                  - alert: AlertDeliveryFailing
                    expr: increase(alertmanager_notifications_failed_total[15m]) > 0
                    for: 5m
                    labels:
                      severity: critical
                    annotations:
                      summary: "Alerts are not delivered by {{ $labels.integration }}"
                      description: "Alertmanager failed to send notifications by {{ $labels.integration }} in the last 15 minutes."
          ''
        ];
      };
    };

    scrape =
      { config, ... }:
      [
        {
          name = "alertmanager";
          metricsPath = "/metrics";
          interval = "15s";
          scrapePort = config.services.prometheus.alertmanager.port;
          hostIp = config.services.mesh.ip;
        }
      ];
  };
}
