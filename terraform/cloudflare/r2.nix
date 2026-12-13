{ config, lib, ... }:
let
  accountId = config.resource.cloudflare_zone.keyruu-de.account.id;
in
{
  resource.cloudflare_r2_bucket.package-cache = {
    account_id = accountId;
    name = "shinyflakes-package-cache";
    lifecycle.prevent_destroy = true;
  };

  resource.cloudflare_r2_custom_domain.package-cache = {
    account_id = accountId;
    bucket_name = lib.tfRef "cloudflare_r2_bucket.package-cache.name";
    zone_id = lib.tfRef "cloudflare_zone.keyruu-de.id";
    domain = "cache.keyruu.de";
    enabled = true;
  };
}
