{ pkgs, ... }:
let
  # Provisioning reads a dump of the provider's schema. Regenerate it with
  # `tofu providers schema -json` when an update changes resources:
  # modules/aspects/server/pocket-id/_provider/provider-schema.json
  # update: nix-update --override-filename=packages/terraform-provider-pocketid.nix
  version = "3.2.0";
in
pkgs.terraform-providers.mkProvider {
  owner = "pocket-id";
  repo = "terraform-provider-pocketid";
  rev = "v${version}";
  spdx = "MIT";
  hash = "sha256-McVHTTXJWmv61QUCJkcyaH0DAuivss0YI2q5x2MS92I=";
  vendorHash = "sha256-dX3VW+4k/4A++qU3Z48jKQzxXYZyKZineTdXFNHWyzQ=";
  homepage = "https://registry.terraform.io/providers/pocket-id/pocketid";
}
