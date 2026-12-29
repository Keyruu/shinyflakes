{ den, ... }:
let
  backupWindow = import ./_backup-window.nix;
in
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
                # Only for data loss, or when Gotify itself is unreachable.
                {
                  matchers = [ ''severity="emergency"'' ];
                  receiver = "email";
                  repeat_interval = "24h";
                  continue = true;
                }
                # Alerts still firing after the window are sent then.
                {
                  receiver = "me";
                  mute_time_intervals = [ "backups" ];
                }
              ];
            };

            time_intervals = [
              {
                name = "backups";
                time_intervals = [
                  {
                    times = [
                      {
                        start_time = backupWindow.start;
                        end_time = backupWindow.end;
                      }
                    ];
                    location = backupWindow.timezone;
                  }
                ];
              }
            ];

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
                      summary: "{{ $labels.job }} on {{ $labels.host }} is down"
                      description: "Prometheus could not scrape {{ $labels.instance }} for more than 1 minute."
                  - alert: HostOutOfDiskSpace
                    expr: ((node_filesystem_avail_bytes * 100) / node_filesystem_size_bytes < 10 and ON (instance, device, mountpoint) node_filesystem_readonly == 0)
                    for: 2m
                    labels:
                      severity: critical
                    annotations:
                      summary: "{{ $labels.host }} is out of disk space on {{ $labels.mountpoint }}"
                      description: "Disk is almost full (< 10% left)\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostOutOfMemory
                    expr: (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100 < 10)
                    for: 2m
                    labels:
                      severity: critical
                    annotations:
                      summary: "{{ $labels.host }} is out of memory"
                      description: "Node memory is filling up (< 10% left)\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostSystemdServiceCrashed
                    expr: (node_systemd_unit_state{state="failed",name!="user@0.service"} == 1)
                    for: 1m
                    labels:
                      severity: warning
                    annotations:
                      summary: "{{ $labels.name }} failed on {{ $labels.host }}"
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
                      summary: "Comin has been suspended on {{ $labels.host }} for 1 hour"
                      description: "Comin suspended for too long\n  VALUE = {{ $value }}\n  LABELS = {{ $labels }}"
                  - alert: HostDiskFillingUp
                    expr: |
                      predict_linear(node_filesystem_avail_bytes{fstype=~"ext4|xfs|btrfs|zfs",mountpoint!="/nix/store"}[2d], 3 * 86400) < 0
                      and node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.3
                    for: 1h
                    labels:
                      severity: warning
                    annotations:
                      summary: "{{ $labels.mountpoint }} is filling up on {{ $labels.host }}"
                      description: "At the rate of the last 2 days, {{ $labels.mountpoint }} is full within 3 days."
                  - alert: RebootPending
                    # Comin's flag drops to 0 when comin restarts, so `for: 2d` would
                    # keep resetting. Compare with 2 days ago and rule out a reboot since.
                    expr: |
                      comin_need_to_reboot == 1
                      and max_over_time(comin_need_to_reboot[6h] offset 2d) == 1
                      and on(host) time() - node_boot_time_seconds > 54 * 3600
                    for: 5m
                    labels:
                      severity: warning
                    annotations:
                      summary: "Reboot pending on {{ $labels.host }}"
                      description: "{{ $labels.host }} has needed a reboot for more than 2 days."
                  - alert: AlertDeliveryFailing
                    # One failure keeps this true for 15 minutes, so 30m means
                    # deliveries keep failing.
                    expr: increase(alertmanager_notifications_failed_total[15m]) > 0
                    for: 30m
                    labels:
                      severity: emergency
                    annotations:
                      summary: "Alerts are not delivered by {{ $labels.integration }}"
                      description: "Alertmanager has been failing to send notifications by {{ $labels.integration }} for more than 30 minutes."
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
          inherit (config.networking) hostName;
        }
      ];
  };
}
