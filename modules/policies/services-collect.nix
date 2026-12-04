{ den, ... }:
let
  inherit (den.lib.policy) pipe;
in
{
  den.quirks.dashboard = {
    description = "Service dashboard cards for shard's HTML UI";
  };
  den.quirks.monitor = {
    description = "Service health checks for glass's gatus";
  };
  den.quirks.scrape = {
    description = "Service metrics endpoints for glass's prometheus";
  };
  den.quirks.public-proxy = {
    description = "Service reverse-proxy entries for shard's caddy";
  };
  den.quirks.oidc-config = {
    description = "OIDC client config for shard's authelia";
  };

  # i couldn't get withProvenance working :(
  den.policies.collect-service-facts = { host, ... }: [
    (pipe.from "dashboard" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "monitor" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "scrape" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "public-proxy" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "oidc-config" [ (pipe.collect ({ host, ... }: true)) ])
  ];

  den.schema.host.includes = [ den.policies.collect-service-facts ];
}
