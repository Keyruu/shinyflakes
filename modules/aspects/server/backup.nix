{ ... }:
{
  den.aspects.server.backup = {
    nixos = { config, pkgs, ... }: {
      systemd.services.restic-rest-server = {
        after = [ "zfs-encrypted.target" ];
        requires = [ "zfs-encrypted.target" ];
        wantedBy = [ "zfs-encrypted.target" ];
      };
      users.groups.restic = { };
      users.users.restic = {
        isSystemUser = true;
        group = "restic";
      };
      sops = {
        secrets = {
          resticHtpasswd = {
            owner = "restic";
            group = "restic";
          };
          resticServerPassword = { };
          resticB2Password = { };
          b2GlassResticAccessKey = { };
          b2GlassResticSecretKey = { };
        };
        templates = {
          "resticRepo".content =
            "rest:http://lucas:${config.sops.placeholder.resticServerPassword}@127.0.0.1:8004/restic";
          "restic-b2.env".content = # sh
            ''
              RESTIC_FROM_REPOSITORY=rest:http://lucas:${config.sops.placeholder.resticServerPassword}@127.0.0.1:8004/restic
              RESTIC_FROM_PASSWORD_FILE=${config.sops.secrets.resticPassword.path}
              RESTIC_REPOSITORY=s3:https://s3.eu-central-003.backblazeb2.com/keyruu-restic-backup/restic
              RESTIC_PASSWORD_FILE=${config.sops.secrets.resticB2Password.path}
              AWS_ACCESS_KEY_ID=${config.sops.placeholder.b2GlassResticAccessKey}
              AWS_SECRET_ACCESS_KEY=${config.sops.placeholder.b2GlassResticSecretKey}
            '';
        };
      };

      services.restic = {
        defaults.repoFile = config.sops.templates."resticRepo".path;
        server = {
          enable = true;
          dataDir = "/main/backup";
          listenAddress = "8004";
          htpasswd-file = config.sops.secrets.resticHtpasswd.path;
        };
      };

      systemd.services.restic-copy-to-b2 = {
        description = "Copy restic snapshots to B2";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];

        serviceConfig = {
          Type = "oneshot";
          User = "root";
          EnvironmentFile = config.sops.templates."restic-b2.env".path;
        };

        script =
          let
            resticCmd = "${pkgs.restic}/bin/restic";
          in
          # sh
          ''
            ${resticCmd} cat config 2>/dev/null || \
            env -u RESTIC_FROM_REPOSITORY ${resticCmd} init

            ${resticCmd} copy

            env -u RESTIC_FROM_REPOSITORY ${resticCmd} forget --prune \
              --keep-weekly 4 \
              --keep-monthly 4 \
              --keep-yearly 2
          '';
      };

      systemd.timers.restic-copy-to-b2 = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
        };
      };

      networking.firewall.extraInputRules = ''
        ip saddr 10.67.0.1 tcp dport ${config.services.restic.server.listenAddress} accept
      '';
    };

    # Covers the restic timers of every host, so it belongs here and not in
    # options/backup.nix, which each host includes.
    alerts = [
      {
        service = "restic";
        name = "BackupOverdue";
        # Timers report 0 after a reboot until they next run. The last two terms
        # skip removed timers and ones newer than 36 hours.
        expr = ''
          time() - max_over_time(node_systemd_timer_last_trigger_seconds{name=~"restic-.+"}[2d]) > 36 * 3600
          and node_systemd_timer_last_trigger_seconds
          and node_systemd_timer_last_trigger_seconds offset 36h
        '';
        for = "10m";
        severity = "critical";
        summary = "Backup overdue: {{ $labels.name }}";
        description = "{{ $labels.name }} on {{ $labels.instance }} has not started for more than 36 hours.";
      }
    ];
  };
}
