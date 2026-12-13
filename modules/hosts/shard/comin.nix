{ ... }:
{
  den.aspects.shard.nixos = {
    networking.hosts."10.67.0.2" = [ "deploy-cache.lab.keyruu.de" ];

    services.comin.manifest = {
      url = "https://deploy-cache.lab.keyruu.de/releases/shard.json";
      cacheUrl = "https://deploy-cache.lab.keyruu.de";
      operation = "switch";
    };
  };
}
