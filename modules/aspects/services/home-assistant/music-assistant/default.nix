{ ... }:
{
  den.aspects.services.home-assistant.music-assistant.nixos =
    { config, pkgs, ... }:
    let
      my = config.services.my.music-assistant;

      # Update this path when the image changes Python minor version.
      site = "/app/venv/lib/python3.14/site-packages";

      # The YouTube Music provider installs yt-dlp with uv on every start. The
      # venv is read-only, so send that to a tmpfs. The .pth file appends it to
      # sys.path, after the packages of the image.
      runtimePackages = "/run/ma-packages";
      uvConfig = pkgs.writeText "music-assistant-uv.toml" ''
        [pip]
        target = "${runtimePackages}"
      '';
      runtimePackagesPth = pkgs.writeText "ma-packages.pth" ''
        ${runtimePackages}
      '';
    in
    {
      networking.firewall.interfaces = {
        eth0.allowedTCPPorts = [
          8095
          8097
        ];
        # shard's caddy proxies music.peeraten.net here over the mesh
        "${config.services.mesh.interface}".allowedTCPPorts = [ 8095 ];
      };

      services.my.music-assistant = {
        port = 8095;
        domain = "music.peeraten.net";
        proxy = {
          enable = true;
        };
        backup.enable = true;
        stack = {
          enable = true;
          user = {
            enable = true;
            uid = 2997;
            gid = 2997;
          };
          directories = [ "data" ];
          # No memory limit: the server reads it as the system's RAM and turns
          # off the audio analysis providers below 4 to 6 GB.
          security = {
            enable = true;
            pidsLimit = 1024;
          };
          containers = {
            music-assistant.containerConfig = {
              image = "ghcr.io/music-assistant/server:2.11.2";
              user = "${toString my.stack.user.uid}:${toString my.stack.user.gid}";
              # AirPlay 2 multi-room sync binds the PTP ports, UDP 319 and 320.
              addCapabilities = [ "NET_BIND_SERVICE" ];
              tmpfses = [ "${runtimePackages}:mode=1777,size=256m" ];
              environments = {
                TZ = "Europe/Berlin";
                # numba needs a writable cache or the analysis providers don't load
                HOME = "/tmp";
                UV_CONFIG_FILE = "/etc/uv.toml";
              };
              exposePorts = [ "8095" ];
              volumes = [
                # U: older data is owned by root, chown it to the container user
                "${my.stack.path}/data:/data:U"
                "${uvConfig}:/etc/uv.toml:ro"
                "${runtimePackagesPth}:${site}/ma-packages.pth:ro"
              ];
              networks = [ "host" ];
            };
          };
        };
      };
    };
}
