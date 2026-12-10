{ ... }:
{
  den.aspects.services.home-assistant.music-assistant.nixos =
    {
      config,
      pkgs,
      inputs',
      ...
    }:
    let
      my = config.services.my.music-assistant;
      duxImage = inputs'.dux-lyrics.packages.docker;

      frontend = pkgs.callPackage ./_frontend.nix { };

      # Update this path when the stock image changes Python minor version.
      site = "/app/venv/lib/python3.14/site-packages";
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
          directories = [
            "data"
            # The lyrics helper runs as nobody and only needs its cache writable.
            {
              path = "dux-cache";
              mode = "0755";
              owner = "65534";
              group = "65534";
            }
          ];
          security.enable = false;
          containers = {
            music-assistant.containerConfig = {
              image = "ghcr.io/music-assistant/server:2.10.16";
              environments.TZ = "Europe/Berlin";
              exposePorts = [ "8095" ];
              volumes = [
                "${my.stack.path}/data:/data"
                # Karaoke patches from dux-lyrics-deploy in the Music Assistant checkout.
                "${./patches/controller.py}:${site}/music_assistant/controllers/metadata/controller.py:ro"
                "${./patches/lrclib_provider.py}:${site}/music_assistant/providers/lrclib/__init__.py:ro"
                "${frontend}:${site}/music_assistant_frontend:ro"
              ];
              networks = [ "host" ];
            };

            dux-lyrics = {
              dependsOn = [ "music-assistant" ];
              containerConfig = {
                image = "docker-archive:${duxImage}";
                networks = [ "host" ];
                volumes = [ "${my.stack.path}/dux-cache:/data" ];
                environments = {
                  # LRCLIB can't send a bearer token, so keep the helper loopback-only.
                  DUX_LYRICS_ADDR = "127.0.0.1:8787";
                  DUX_LYRICS_CACHE_DIR = "/data";
                };
              };
            };
          };
        };
      };
    };
}
