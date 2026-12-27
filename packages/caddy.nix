{ pkgs, ... }:
let
  # update: datasource=go depName=github.com/corazawaf/coraza-caddy/v2
  corazaCaddyVersion = "v2.7.1";
  # update: datasource=go depName=github.com/hslatman/caddy-crowdsec-bouncer
  caddyCrowdsecVersion = "v0.15.2";
  # update: datasource=go depName=github.com/mholt/caddy-ratelimit
  caddyRatelimitVersion = "v0.1.0";
  # update: datasource=go depName=github.com/porech/caddy-maxmind-geolocation
  caddyMaxmindVersion = "v1.0.3";
in
pkgs.caddy.withPlugins {
  plugins = [
    "github.com/corazawaf/coraza-caddy/v2@${corazaCaddyVersion}"
    "github.com/hslatman/caddy-crowdsec-bouncer@${caddyCrowdsecVersion}"
    "github.com/mholt/caddy-ratelimit@${caddyRatelimitVersion}"
    "github.com/porech/caddy-maxmind-geolocation@${caddyMaxmindVersion}"
    # The crowdsec plugin pulls in a newer jsonschema that coraza, its only
    # user, doesn't compile with. Keep the versions from coraza's go.mod.
    "github.com/kaptinlin/go-i18n=github.com/kaptinlin/go-i18n@v0.1.4"
    "github.com/kaptinlin/jsonschema=github.com/kaptinlin/jsonschema@v0.4.6"
  ];
  hash = "sha256-fHemDm4Yxn3ithwjm6RmDFlfzl1TIQJt93R4vwO8FkA=";
}
