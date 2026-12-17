{ pkgs }:
pkgs.terraform-providers.mkProvider {
  owner = "pocket-id";
  repo = "terraform-provider-pocketid";
  rev = "v3.1.0";
  spdx = "MIT";
  hash = "sha256-WG2MmgojOd0FDYtap3KBh8WJv4Wt2ZK1oLmNnMnG5FI=";
  vendorHash = "sha256-dX3VW+4k/4A++qU3Z48jKQzxXYZyKZineTdXFNHWyzQ=";
  homepage = "https://registry.terraform.io/providers/pocket-id/pocketid";
}
