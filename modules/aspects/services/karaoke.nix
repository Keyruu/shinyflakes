{ ... }:
{
  den.aspects.services.karaoke = {
    nixos = { config, ... }:
      let
        karaokeDomain = "einfachnextlevel.karaoke.keyruu.de";
      in
      {
        sops.secrets = {
          karaokeAdminPassword = { };
          # readable by the container's user only
          karaokeCookies = {
            uid = 1000;
            mode = "0400";
          };
        };
        sops.templates."pikaraoke.env" = {
          restartUnits = [
            "karaoke.service"
          ];
          content = ''
            KARAOKE_ADMIN_PASSWORD=${config.sops.placeholder.karaokeAdminPassword}
          '';
        };

        # Visitors control what this container downloads, so it only gets the
        # internet and DNS. The chains run before the main firewall, which trusts
        # container networks.
        networking.nftables.tables.karaoke = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority filter - 1; policy accept;
              iifname != "karaoke" accept
              ct state established,related accept
              meta l4proto { tcp, udp } th dport 53 accept
              drop
            }

            chain forward {
              type filter hook forward priority filter - 1; policy accept;
              iifname != "karaoke" accept
              ct state established,related accept
              meta nfproto ipv6 drop
              ip daddr {
                0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16,
                172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3
              } drop
            }
          '';
        };

        services.my.karaoke = {
        monitor = { enable = false; };
          stack = {
            enable = true;
            directories = [
              {
                path = "songs";
                mode = "0755";
                owner = "1000";
                group = "1000";
              }
            ];
            network.enable = true;
            security = {
              enable = true;
              # /tmp counts towards this
              memoryLimit = "2g";
              pidsLimit = 512;
            };

            containers = {
              karaoke = {
                containerConfig = {
                  # update: changelog=vicwomg/pikaraoke
                  image = "docker.io/vicwomg/pikaraoke:1.23.0";
                  publishPorts = [ "${config.services.mesh.ip}:5555:5555" ];
                  entrypoint = [
                    "python3"
                    "-P"
                    "-c"
                    # Python instead of the pikaraoke command, to keep the admin
                    # password off the process list and to patch the preview below.
                    ''
                      import os, shutil, sys

                      # yt-dlp writes back to its cookie file
                      shutil.copyfile("/app/cookies-ro.txt", "/tmp/cookies.txt")
                      os.chmod("/tmp/cookies.txt", 0o600)

                      sys.argv = [
                          "pikaraoke",
                          "--headless",
                          "-u", "https://${karaokeDomain}",
                          "--admin-password", os.environ.pop("KARAOKE_ADMIN_PASSWORD"),
                          "--limit-user-songs-by", "3",
                          # The trailing -- matters: the visitor's URL comes right after it
                          # and could otherwise be a yt-dlp option that runs commands.
                          "--ytdl-args=--cookies /tmp/cookies.txt --",
                      ]

                      from pikaraoke.app import main
                      from pikaraoke.lib import youtube_dl

                      # Without this, visitors can make yt-dlp fetch any internal URL.
                      youtube_dl.yt_dlp_cmd += ["--use-extractors", "youtube.*"]

                      # Previews ignore --ytdl-args, so keep options out here.
                      resolve = youtube_dl._resolve_stream_url
                      youtube_dl._resolve_stream_url = (
                          lambda url: resolve(url) if url.startswith("https://") else None
                      )

                      main()
                    ''
                  ];
                  # only the mounts below are writable
                  readOnlyTmpfs = false;
                  imageVolume = "ignore";
                  tmpfses = [
                    # Holds the playing song's transcode. Too small and long videos
                    # stop early.
                    "/tmp:rw,nosuid,nodev,noexec,size=1g,mode=1777"
                    # Settings and play history, already lost on every restart.
                    "/home/pikaraoke/.pikaraoke:rw,nosuid,nodev,noexec,size=64m,mode=1777"
                  ];
                  volumes = [
                    "/etc/stacks/karaoke/songs:/home/pikaraoke/pikaraoke-songs:nosuid,nodev,noexec"
                    # Anonymous: pikaraoke compiles its translations and updates
                    # yt-dlp in here on every start.
                    "/app/.venv"
                    "${config.sops.secrets.karaokeCookies.path}:/app/cookies-ro.txt:ro"
                  ];
                  environmentFiles = [ config.sops.templates."pikaraoke.env".path ];
                };
              };
            };
          };
        };
      };
  };
}
