{ pkgs, ... }:
let
  # update: datasource=go depName=github.com/corazawaf/coraza-caddy/v2
  corazaCaddyVersion = "v2.7.1";
  # update: datasource=go depName=github.com/mholt/caddy-ratelimit
  caddyRatelimitVersion = "v0.1.0";
  # update: datasource=go depName=github.com/porech/caddy-maxmind-geolocation
  caddyMaxmindVersion = "v1.0.3";
in
pkgs.caddy.withPlugins {
  plugins = [
    "github.com/corazawaf/coraza-caddy/v2@${corazaCaddyVersion}"
    "github.com/mholt/caddy-ratelimit@${caddyRatelimitVersion}"
    "github.com/porech/caddy-maxmind-geolocation@${caddyMaxmindVersion}"
  ];
  hash = "sha256-ohpQ9SFiLLgHs9QFz+M+0+pWp7KS/NhfvP+3I1louso=";
}
