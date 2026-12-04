{ lib, ... }:
{
  resource.hcloud_server = {
    shard = {
      name = "shard";
      delete_protection = true;
      rebuild_protection = true;
      server_type = "cx22";
      image = "ubuntu-24.04";
      location = "nbg1";
      firewall_ids = [
        (lib.tfRef "hcloud_firewall.cloudflare-https.id")
        (lib.tfRef "hcloud_firewall.turn.id")
      ];
      labels = {
        iac = "";
      };
    };
  };

  resource.hcloud_volume.shard_nix_store = {
    name = "sleipnir-nix-store";
    size = 40;
    location = "nbg1";
    delete_protection = true;
    lifecycle.prevent_destroy = true;
  };

  resource.hcloud_volume_attachment.shard_nix_store = {
    volume_id = lib.tfRef "hcloud_volume.shard_nix_store.id";
    server_id = lib.tfRef "hcloud_server.shard.id";
    # Detaching this volume takes /nix offline.
    lifecycle.prevent_destroy = true;
  };

  import = [
    {
      to = "hcloud_volume.shard_nix_store";
      id = "107739202";
    }
    {
      to = "hcloud_volume_attachment.shard_nix_store";
      id = "107739202";
    }
  ];

  moved = [
    {
      from = "hcloud_server.sleipnir";
      to = "hcloud_server.shard";
    }
  ];

  output = {
    shard_ipv4 = {
      value = lib.tfRef "hcloud_server.shard.ipv4_address";
    };
  };
}
