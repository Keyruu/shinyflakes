{ ... }:
{
  # Loopback-only JSON search API for the Home Assistant voice assistant.
  den.aspects.services.searxng.nixos =
    { config, pkgs, ... }:
    let
      my = config.services.my.searxng;
      settings = (pkgs.formats.yaml { }).generate "searxng-settings.yml" {
        use_default_settings = true;
        search = {
          default_lang = "auto";
          formats = [
            "html"
            "json"
          ];
        };
        # SearXNG refuses to start with its default key. Nothing here relies on
        # it: there are no user sessions, no image proxy and no limiter.
        server.secret_key = "unused-loopback-only";
      };
    in
    {
      services.my.searxng = {
        title = "SearXNG";
        description = "Web search for the voice assistant.";
        port = 4899;
        monitor.url = "http://127.0.0.1:${toString my.port}/healthz";
        stack = {
          enable = true;
          security.enable = true;
          containers.searxng.containerConfig = {
            image = "docker.io/searxng/searxng:2026.12.29-520f91eae";
            user = "977:977";
            publishPorts = [ "127.0.0.1:${toString my.port}:8080" ];
            volumes = [ "${settings}:/etc/searxng/settings.yml:ro" ];
            tmpfses = [ "/var/cache/searxng:mode=1777" ];
          };
        };
      };
    };
}
