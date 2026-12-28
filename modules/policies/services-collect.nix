{ den, ... }:
let
  inherit (den.lib.policy) pipe;
in
{
  den.quirks.monitor = {
    description = "Service health checks for glass's gatus";
  };
  den.quirks.scrape = {
    description = "Service metrics endpoints for glass's prometheus";
  };
  den.quirks.alerts = {
    description = "Alert rules for glass's prometheus";
  };
  den.quirks.public-proxy = {
    description = "Service reverse-proxy entries for shard's caddy";
  };
  den.quirks.oidc-config = {
    description = "OIDC client configuration for shard";
  };

  # i couldn't get withProvenance working :(
  den.policies.collect-service-facts = { host, ... }: [
    (pipe.from "monitor" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "scrape" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "alerts" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "public-proxy" [ (pipe.collect ({ host, ... }: true)) ])
    (pipe.from "oidc-config" [ (pipe.collect ({ host, ... }: true)) ])
  ];

  den.schema.host.includes = [ den.policies.collect-service-facts ];
}
