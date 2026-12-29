{ lib, ... }:
{
  imports = [ ./modules/dns.nix ];

  moved = [
    {
      from = "cloudflare_dns_record.a-sleipnir-keyruu-de";
      to = "cloudflare_dns_record.a-shard-keyruu-de";
    }
    {
      from = "cloudflare_dns_record.cname-sleipnir-peeraten-net";
      to = "cloudflare_dns_record.cname-shard-peeraten-net";
    }
  ];

  cloudflare.zones = {
    "keyruu.de" = {
      zoneId = lib.tfRef "cloudflare_zone.keyruu-de.id";
      records = {
        a = {
          shard = {
            content = lib.tfRef "hcloud_server.shard.ipv4_address";
            proxied = false;
            cnames = [
              "sorryihavetodothis"
              "files"
              "atuin"
              "git"
              "knot"
              "tack"
              "nixbot"
              "fm"
              "scrobble"
              "oblivion"
              "notify"
              "shinyflakes"
              "a"
              "@"
              "*"
            ];
          };
        };

        cname = {
          "pds" = {
            content = "shard.keyruu.de";
            proxied = true;
          };
          "key1._domainkey" = {
            content = "key1.keyruu.de._domainkey.migadu.com";
            proxied = false;
          };
          "key2._domainkey" = {
            content = "key2.keyruu.de._domainkey.migadu.com";
            proxied = false;
          };
          "key3._domainkey" = {
            content = "key3.keyruu.de._domainkey.migadu.com";
            proxied = false;
          };
          "autoconfig" = {
            content = "autoconfig.migadu.com";
            proxied = false;
          };
          "*.karaoke" = {
            content = "shard.keyruu.de";
            proxied = false;
          };
        };

        mx = {
          "@" = {
            "10" = {
              content = "aspmx1.migadu.com";
              priority = 10;
            };
            "20" = {
              content = "aspmx2.migadu.com";
              priority = 20;
            };
          };
          "*" = {
            mx1 = {
              content = "aspmx1.migadu.com";
              priority = 10;
            };
            mx2 = {
              content = "aspmx2.migadu.com";
              priority = 20;
            };
          };
          "send.lab".ses = {
            content = "feedback-smtp.us-east-1.amazonses.com";
            priority = 10;
          };
        };

        txt = {
          "@" = {
            protonmail-verification.content = "protonmail-verification=62673f2072dc24b4ddfbd6b529e4a739015bf114";
            spf.content = "v=spf1 include:spf.migadu.com -all";
            migadu-verification.content = "hosted-email-verify=1wxdfhns";
            google-site-verification.content = "google-site-verification=6ZOB7yh6i5vdXQ5cFR7xc2-cG4btBGLHTCP9oiPQAVo";
          };
          "_dmarc".dmarc.content =
            "v=DMARC1; p=reject; rua=mailto:003e8edaf3ba4b5c87763b1d392a3ae4@dmarc-reports.cloudflare.net,mailto:dmarc@keyruu.de";
          "resend._domainkey.lab".resend-domainkey.content =
            "p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCbrRffh6/aF6JKZu50SLBE2fJap8FZUqVgl2ZFrd5H9qm1R36UAB4vnXKTP1FYjxg50uEWzOHeUSylzCHmPJElAl8kC0kdI8z2v7FT3NF8HuX3P3FoeXcibj7ryNWgYbC7MG2yZz4KSLS9cbXzAY8h4BqieW5IlkAYMKIcDgGpRwIDAQAB";
          "send.lab".spf.content = "v=spf1 include:amazonses.com ~all";
          "_atproto".handle.content = "did=did:plc:tslldt2xzl33vemmc7ikjtz7";
          # CI bot account (nixbot/updater identity on the knot)
          "_atproto.ci-bot".handle.content = "did=did:plc:zd2m44q52v7734uccrwoa2ni";
        };
      };
    };

    "peeraten.net" = {
      zoneId = lib.tfRef "cloudflare_zone.peeraten-net.id";
      records.cname = {
        shard = {
          content = "shard.keyruu.de";
          proxied = false;
          cnames = [
            "calendar"
            "hass"
            "headscale"
            "id"
            "chat"
            "norish"
            "requests"
            "status"
            "music"
          ];
        };
        matrix = {
          content = "shard.peeraten.net";
          proxied = false;
        };
        livekit = {
          content = "shard.peeraten.net";
          proxied = false;
        };
        matrix-rtc = {
          content = "shard.peeraten.net";
          proxied = false;
        };
        turn = {
          content = "shard.peeraten.net";
          proxied = false;
        };
        # Keep the client IP visible to the fail2ban jail on shard.
        tv = {
          content = "shard.peeraten.net";
          proxied = false;
        };
        "*.tunnel" = {
          content = "shard.peeraten.net";
          proxied = false;
        };
      };
    };

    "buymeaspezi.com" = {
      zoneId = lib.tfRef "cloudflare_zone.buymeaspezi-com.id";
      records = {
        cname."@".content = "shard.keyruu.de";

        txt."@" = {
          spf.content = "v=spf1 +a +mx ?all";
          google-site-verification.content = "google-site-verification=Xp1JOYijsYthBvjSkm2CNNxYkGNTXMw4aUCOABtxfi0";
        };
      };
    };

    "quackster.party" = {
      zoneId = lib.tfRef "cloudflare_zone.quackster-party.id";
      # atproto account on pds.keyruu.de
      records.txt."_atproto".handle.content = "did=did:plc:apvdfae4ei4q3chztbyot7fo";
    };
  };
}
