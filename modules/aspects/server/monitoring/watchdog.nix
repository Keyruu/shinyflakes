# Alerts when the monitoring host can't. Runs on the host with Gotify, so it
# still delivers when the Prometheus host or its uplink is down. The reverse
# case, this host being down, is covered by Alertmanager's email receiver.
{ den, ... }:
{
  den.aspects.server.monitoring-watchdog.nixos =
    { config, pkgs, ... }:
    let
      glassIp = den.people.lucas.devices.glass.ip;
      gotifyUrl = "http://127.0.0.1:${toString config.services.my.gotify.port}";

      watchdog = pkgs.writeShellApplication {
        name = "monitoring-watchdog";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
          pkgs.gotify-cli
        ];
        text = ''
          # Empty unless Alertmanager is up and Prometheus evaluates its rules.
          query='up{job="alertmanager"} == 1 and on() (time() - max(prometheus_rule_group_last_evaluation_timestamp_seconds{job="prometheus"}) < 300)'
          state="$STATE_DIRECTORY/failures"

          notify() {
            GOTIFY_TOKEN=$(< "$CREDENTIALS_DIRECTORY/gotify-token")
            export GOTIFY_TOKEN
            gotify push --url ${gotifyUrl} --title "$1" --priority "$2" "$3"
          }

          failures=0
          if [ -s "$state" ]; then
            failures=$(< "$state")
          fi

          # A failed push exits before the state is saved, so the next run retries.
          if curl --silent --show-error --fail --max-time 20 \
            --resolve monitoring.lab.keyruu.de:443:${glassIp} \
            --get --data-urlencode "query=$query" \
            https://monitoring.lab.keyruu.de/prometheus/api/v1/query |
            jq --exit-status '.data.result | length > 0' > /dev/null; then
            if [ "$failures" -ge 3 ]; then
              notify "Monitoring is back" 4 "Prometheus and Alertmanager on glass are working again."
            fi
            echo 0 > "$state"
          else
            failures=$((failures + 1))
            # After about 6 minutes, then once a day.
            if [ $((failures % 720)) -eq 3 ]; then
              notify "Monitoring is down" 8 "shard can't confirm that Prometheus and Alertmanager on glass are working. Other alerts may not arrive."
            fi
            echo "$failures" > "$state"
          fi
        '';
      };
    in
    {
      systemd.services.monitoring-watchdog = {
        description = "Check that Prometheus and Alertmanager on glass work";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${watchdog}/bin/monitoring-watchdog";
          DynamicUser = true;
          StateDirectory = "monitoring-watchdog";
          LoadCredential = "gotify-token:${config.sops.secrets.cominGotifyToken.path}";
        };
      };

      systemd.timers.monitoring-watchdog = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitActiveSec = "2min";
          AccuracySec = "10s";
        };
      };
    };
}
