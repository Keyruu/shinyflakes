{ lib, ... }:
let
  account_id = "e1c020aa1f59e7dd11541054c6e712e3";
in
{
  # Created in the dashboard; can go once applied.
  import = [
    {
      to = "cloudflare_zone.quackster-party";
      id = "e340a15c753f37c34c76eb353863cb9f";
    }
  ];

  resource.cloudflare_zone = {
    keyruu-de = {
      account = {
        id = account_id;
      };
      name = "keyruu.de";
      type = "full";
    };

    peeraten-net = {
      account = {
        id = account_id;
      };
      name = "peeraten.net";
      type = "full";
    };

    buymeaspezi-com = {
      account = {
        id = account_id;
      };
      name = "buymeaspezi.com";
      type = "full";
    };

    quackster-party = {
      account = {
        id = account_id;
      };
      name = "quackster.party";
      type = "full";
    };
  };

  output = {
    zone_keyruu_de_id = {
      value = lib.tfRef "cloudflare_zone.keyruu-de.id";
    };
    zone_peeraten_net_id = {
      value = lib.tfRef "cloudflare_zone.peeraten-net.id";
    };
    zone_buymeaspezi_com_id = {
      value = lib.tfRef "cloudflare_zone.buymeaspezi-com.id";
    };
    zone_quackster_party_id = {
      value = lib.tfRef "cloudflare_zone.quackster-party.id";
    };
    # Set these at Porkbun, where the domain is registered.
    zone_quackster_party_name_servers = {
      value = lib.tfRef "cloudflare_zone.quackster-party.name_servers";
    };
  };
}
