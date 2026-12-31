{ ... }:
{
  den.aspects.services.media.sabnzbd = {
    nixos =
      { config, pkgs, ... }:
      let
        my = config.services.my.sabnzbd;
        # SABnzbd owns the rest of the INI, including credentials and nested server sections.
        configureProxy =
          pkgs.writers.writePython3 "sabnzbd-proxy"
            {
              libraries = [ pkgs.python3Packages.configobj ];
            }
            ''
              from pathlib import Path
              from sys import argv
              from tempfile import NamedTemporaryFile
              from configobj import ConfigObj

              path = Path(argv[1])
              ini = ConfigObj(
                  str(path) if path.exists() else None, file_error=True,
                  encoding="utf-8", interpolation=False,
              )
              misc = ini.setdefault("misc", {})
              # A nonempty local_ranges replaces SABnzbd's defaults.
              local_ranges = misc.get("local_ranges") or [
                  "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
                  "169.254.0.0/16", "fc00::/7", "fe80::/10",
              ]
              if isinstance(local_ranges, str):
                  local_ranges = [local_ranges]
              headscale = "100.69.0.0/24"
              if headscale not in local_ranges:
                  local_ranges = [*local_ranges, headscale]

              host_whitelist = misc.get("host_whitelist") or []
              if isinstance(host_whitelist, str):
                  host_whitelist = [host_whitelist]
              domain = "${my.domain}"
              if domain not in host_whitelist:
                  host_whitelist = [*host_whitelist, domain]

              proxy = {
                  "verify_xff_header": "1",
                  "xff_trusted_hosts": ["::ffff:10.88.0.1"],
                  "local_ranges": local_ranges,
                  "host_whitelist": host_whitelist,
              }
              if any(misc.get(k) != v for k, v in proxy.items()):
                  ini["misc"].update(proxy)
                  with NamedTemporaryFile(
                      dir=path.parent, delete_on_close=False
                  ) as tmp:
                      ini.write(tmp)
                      tmp.close()
                      Path(tmp.name).replace(path)
            '';
      in
      {
        services.my.sabnzbd = {
          zfs = true;
          port = 8022;
          domain = "sabnzbd.lab.keyruu.de";
          proxy.enable = true;
          backup.enable = true;
          stack = {
            enable = true;
            directories = [ "config" ];
            security.enable = false;

            containers = {
              sabnzbd = {
                containerConfig = {
                  # update: changelog=sabnzbd/sabnzbd
                  image = "lscr.io/linuxserver/sabnzbd:5.2.1";
                  environments = {
                    PUID = "0";
                    PGID = "0";
                    TZ = "Europe/Berlin";
                  };
                  volumes = [
                    "/etc/localtime:/etc/localtime:ro"
                    "${my.stack.path}/config:/config"
                    "/main/media/downloads:/data/downloads"
                  ];
                  networks = [
                    "media-gluetun.container"
                  ];
                };
                serviceConfig.ExecStartPre = [ "${configureProxy} ${my.stack.path}/config/sabnzbd.ini" ];
                unitConfig = {
                  After = [ "media-gluetun.service" ];
                  Requires = [ "media-gluetun.service" ];
                };
              };
            };
          };
        };

        virtualisation.quadlet.containers.media-gluetun.containerConfig.publishPorts = [
          "127.0.0.1:${toString my.port}:8085"
        ];
      };
  };
}
