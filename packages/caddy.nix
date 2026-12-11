{ pkgs, ... }:
let
  # renovate: datasource=go depName=github.com/corazawaf/coraza-caddy/v2
  corazaCaddyVersion = "v2.7.0";
  # renovate: datasource=go depName=github.com/greenpau/caddy-security
  caddySecurityVersion = "v1.7.0";
  # renovate: datasource=go depName=github.com/porech/caddy-maxmind-geolocation
  caddyMaxmindVersion = "v1.0.3";
in
pkgs.caddy.withPlugins {
  plugins = [
    "github.com/corazawaf/coraza-caddy/v2@${corazaCaddyVersion}"
    "github.com/greenpau/caddy-security@${caddySecurityVersion}"
    "github.com/porech/caddy-maxmind-geolocation@${caddyMaxmindVersion}"
  ];
  hash = "sha256-YOk859MXALOh+7RkNDgTPVCq6YD98yLxmJ4ZZrHQqj0=";
}
