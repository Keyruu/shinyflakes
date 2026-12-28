{ den, inputs, ... }:
{
  den.aspects.server.headscale = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        port = 8081;

        # Glass's static LAN address, from the people registry (the value
        # modules/hosts/glass/network.nix configures). Not read from the glass
        # host: shard must not evaluate it.
        glassLanIp = den.people.lucas.devices.glass.lanIp;

        networks = config.services.mesh.networks;

        people = lib.mapAttrsToList (name: person: {
          inherit name;
          inherit (person) email canAccess;
        }) den.people;

        client = config.services.my.headscale.oidc;

        clientSecret = config.sops.templates."headscale-oidc-client-secret";

        glassAuthKey = config.sops.secrets.glassTailnetAuthKey.path;

        # DNS is the only tailnet-wide exception to default deny.
        policy = {
          groups = lib.listToAttrs (map (p: lib.nameValuePair "group:${p.name}" [ p.email ]) people);

          tagOwners = {
            "tag:router" = [ "group:lucas" ];
            "tag:server" = [ "group:lucas" ];
          };

          autoApprovers = {
            routes.${networks.home} = [ "tag:router" ];
            exitNode = [ "tag:router" ];
          };

          acls = [
            {
              action = "accept";
              src = [ "tag:server" ];
              dst = [
                "tag:server:*"
                "tag:router:*"
              ];
            }
            {
              # blocky on glass, reached over glass's advertised route
              action = "accept";
              src = [ "autogroup:member" ];
              dst = [ "${glassLanIp}:53" ];
            }
            {
              action = "accept";
              src = [ "group:lucas" ];
              dst = [ "autogroup:internet:*" ];
            }
            {
              action = "accept";
              proto = "tcp";
              src = [ "group:lucas" ];
              dst = [
                "group:lucas:2222"
                "tag:server:7001"
                "tag:server:9090"
                "tag:router:7443"
              ];
            }
          ]
          ++ lib.concatMap (
            p:
            map (net: {
              action = "accept";
              src = [ "group:${p.name}" ];
              dst = [ "${networks.${net}}:*" ];
            }) p.canAccess
          ) people;

          tests = map (
            person:
            let
              privatePorts = [
                "group:lucas:2222"
                "tag:server:7001"
                "tag:server:9090"
                "tag:router:7443"
              ];
            in
            {
              src = person.email;
              accept = [ "${glassLanIp}:53" ] ++ lib.optionals (person.name == "lucas") privatePorts;
              deny = [ "tag:server:2019" ] ++ lib.optionals (person.name != "lucas") privatePorts;
            }
          ) people;

          nodeAttrs = [
            {
              # Clients keep a usable netmap while headscale is down. Key-only
              # cap from tailscale's tailcfg/nodecap; headscale passes it through.
              target = [
                "autogroup:member"
                "autogroup:tagged"
              ];
              attr = [ "cache-network-maps" ];
            }
          ];
        };
      in
      {
        imports = [ inputs.headscale.nixosModules.headscale ];

        sops.secrets.headscaleClientSecret = { };

        # glass's single-use tag:router enrollment key, root-only. Imported by
        # glass-tailnet-key-import once the server is up, when the prefix is
        # not stored yet; a SOPS rotation re-runs that import.
        sops.secrets.glassTailnetAuthKey = {
          restartUnits = [ "glass-tailnet-key-import.service" ];
        };
        sops.templates."headscale-oidc-client-secret" = {
          restartUnits = [ "headscale.service" ];
          # headscale reads the file itself, as its own user, at startup.
          owner = "headscale";
          mode = "0400";
          content = config.sops.placeholder.headscaleClientSecret;
        };

        services.headscale = {
          enable = true;
          settings = {
            server_url = "https://headscale.peeraten.net";

            # behind shard's caddy; gotify publishes 127.0.0.1:8080
            listen_addr = "127.0.0.1:${toString port}";
            metrics_listen_addr = "127.0.0.1:9091";

            prefixes = {
              # must stay inside Tailscale's 100.64.0.0/10
              v4 = "100.69.0.0/24";
              v6 = "fd7a:115c:a1e0::/64";
            };

            dns = {
              # not the control (server_url) or auth (oidc issuer) hostnames
              base_domain = "cove.peeraten.net";
              nameservers.global = [ glassLanIp ];
            };

            policy = {
              mode = "file";
              # In the store on purpose: services.headscale.check.policy then
              # runs `headscale check policy` while building.
              path = pkgs.writeText "headscale-policy.json" (builtins.toJSON policy);
            };

            oidc = {
              issuer = "https://id.peeraten.net";
              client_id = client.clientId;
              # `file:` keeps the plaintext out of the store and the config.
              client_secret = "file:${clientSecret.path}";
              scope = client.scopes;
              allowed_emails = map (p: p.email) people;
              # Only verified addresses may match the tailnet allowlist.
              require_verified_email = true;
              require_provider_at_startup = true;
              # generated yaml carries pkce.enabled/pkce.method, the options the
              # pinned fork declares (nix/options.generated.nix)
              pkce = {
                enabled = client.requirePkce;
                method = client.pkceChallengeMethod;
              };
            };

            derp.server = {
              enabled = true;
              region_id = 999;
              region_code = "shard";
              region_name = "shard";
              # coturn already holds 3478/udp
              stun_listen_addr = "0.0.0.0:3479";
            };
            # derp.urls stays at its default (Tailscale's public map) as the
            # relay fallback next to the embedded server.
          };
        };

        # Only /metrics: the listener also serves debug endpoints.
        services.caddy.extraConfig = ''
          http://:2019/headscale/metrics {
            bind ${config.services.mesh.ip}
            rewrite * /metrics
            reverse_proxy ${config.services.headscale.settings.metrics_listen_addr}
          }
        '';

        # OIDC discovery reaches the local Pocket ID service through Caddy.
        # Restart=always retries every 5s if discovery isn't ready yet.
        systemd.services.headscale = {
          wants = [ "tailscaled-set.service" ];
          after = [
            "tailscaled-set.service"
          ]
          ++ lib.optionals config.services.pocket-id.enable [ "pocket-id.service" ]
          ++ lib.optionals config.services.caddy.enable [ "caddy.service" ];
        };

        # Import glass's key here, on the machine that owns the database, so a
        # fresh DB or a freshly deployed glass both get it before glass joins.
        # The fork's Type=notify makes After= mean the server is ready.
        systemd.services.glass-tailnet-key-import = {
          description = "Import glass's tag:router auth key into headscale";
          after = [ "headscale.service" ];
          # A headscale restart re-runs this; a stored key is a no-op.
          requires = [ "headscale.service" ];
          wantedBy = [ "multi-user.target" ];
          # A SOPS key change must always be able to re-trigger the unit.
          startLimitIntervalSec = 0;
          path = [
            pkgs.coreutils
            pkgs.jq
            config.services.headscale.package
          ];
          environment = {
            HEADSCALE_UNIX_SOCKET = config.services.headscale.settings.unix_socket;
            HEADSCALE_CHECK_UPDATES = "false";
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = 30;
            TimeoutStartSec = "2min";
          };
          script = ''
            set -eu

            authFile=${lib.escapeShellArg glassAuthKey}

            # The full key never reaches an argv, a log or a report: read it
            # in this shell and keep only the non-secret 12-hex prefix.
            line=
            IFS= read -r line < "$authFile" || true
            if [[ ! $line =~ ^hskey-auth-([0-9a-fA-F]{12})-[0-9a-fA-F]{64}$ ]]; then
              echo "glass-tailnet-key-import: $authFile is not a full hskey-auth-<12 hex>-<64 hex> key" >&2
              exit 1
            fi
            prefix=''${BASH_REMATCH[1]}

            # A failed list is not an absent row: never import on a guess.
            if ! list=$(headscale auth keys list --all --output json 2>/dev/null); then
              echo "glass-tailnet-key-import: headscale auth keys list failed" >&2
              exit 1
            fi
            if ! matching=$(printf '%s' "$list" | jq -c --arg p "$prefix" '
              if type == "array" then [ .[] | select(.prefix == $p) ]
              else error("auth keys list is not an array") end
            '); then
              echo "glass-tailnet-key-import: unreadable auth keys list" >&2
              exit 1
            fi

            case $(printf '%s' "$matching" | jq -r 'length') in
              0) ;;
              1)
                verdict=$(printf '%s' "$matching" | jq -r '
                  .[0]
                  | if (.owner != null and .owner.user == null and .owner.tags == ["tag:router"] and .reusable == false)
                    then if (.state == "valid" or .state == "used") then "present"
                      elif (.state == "expired" or .state == "revoked") then "rotate-" + .state
                      else "collision" end
                    else "collision" end
                ')
                case "$verdict" in
                  present)
                    echo "glass-tailnet-key-import: tag:router key $prefix is already stored" >&2
                    exit 0
                    ;;
                  rotate-*)
                    echo "glass-tailnet-key-import: tag:router key $prefix is ''${verdict#rotate-}; rotate glassTailnetAuthKey" >&2
                    exit 1
                    ;;
                  *)
                    echo "glass-tailnet-key-import: tag:router key $prefix has an unexpected owner, state or reuse; refusing to import" >&2
                    exit 1
                    ;;
                esac
                ;;
              *)
                echo "glass-tailnet-key-import: $prefix matches more than one stored key" >&2
                exit 1
                ;;
            esac

            # --key-file lets the server read the secret; only the path is on
            # the command line. --expiry keeps the key single-use for one hour.
            if ! headscale auth keys create tag:router --expiry 1h --key-file "$authFile" >/dev/null; then
              echo "glass-tailnet-key-import: importing tag:router key $prefix failed" >&2
              exit 1
            fi
            echo "glass-tailnet-key-import: imported tag:router key $prefix" >&2
          '';
        };

        networking.firewall.allowedUDPPorts = [ 3479 ];

        # shard joins the tailnet it controls. Not services.tailscale.authKeyFile:
        # tailscaled-autoconnect passes the key in argv, and the key must only
        # live in a root-owned runtime file.
        services.tailscale = {
          enable = true;
          port = 41641;
          openFirewall = true;
          # OIDC discovery must not depend on Tailnet DNS on the control server.
          extraSetFlags = [ "--accept-dns=false" ];
        };

        systemd.services.tailnet-selfjoin = {
          description = "Join shard to its local headscale tailnet";
          after = [
            "headscale.service"
            "tailscaled.service"
            "network-online.target"
          ];
          wants = [
            "tailscaled.service"
            "network-online.target"
          ];
          # A headscale restart restarts this unit; the key file survives in /run.
          requires = [ "headscale.service" ];
          wantedBy = [ "multi-user.target" ];
          startLimitIntervalSec = 300;
          startLimitBurst = 4;
          path = [
            pkgs.coreutils
            pkgs.openssl
            pkgs.jq
            config.services.headscale.package
            config.services.tailscale.package
          ];
          environment = {
            HEADSCALE_UNIX_SOCKET = config.services.headscale.settings.unix_socket;
            HEADSCALE_CHECK_UPDATES = "false";
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = 15;
            TimeoutStartSec = "6min";
            UMask = "0077";
          };
          script = ''
            set -eu

            authFile=/run/tailnet-selfjoin/authkey

            # A fresh daemon can stay in NoState until its first `tailscale up`.
            state=
            for _ in $(seq 60); do
              state=$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // empty' || true)
              case "$state" in
                Running) exit 0 ;;
                NoState | NeedsLogin | NeedsMachineAuth | Stopped) break ;;
              esac
              sleep 1
            done
            case "$state" in
              NoState | NeedsLogin | NeedsMachineAuth | Stopped) ;;
              *)
                echo "tailnet-selfjoin: tailscaled stayed in state ''${state:-unknown}" >&2
                exit 1
                ;;
            esac

            # The admin socket serves before the control listener is usable.
            ready=
            for _ in $(seq 60); do
              if headscale debug health >/dev/null 2>&1; then
                ready=1
                break
              fi
              sleep 1
            done
            [ "$ready" = 1 ] || {
              echo "tailnet-selfjoin: headscale is not healthy" >&2
              exit 1
            }

            # One imported key per boot: retries reuse the file and a reboot
            # clears /run, so failed boots do not pile up keys.
            if [ ! -f "$authFile" ]; then
              install -d -m 0700 "$(dirname "$authFile")"
              (
                umask 077
                set -C
                printf 'hskey-auth-%s-%s\n' "$(openssl rand -hex 6)" "$(openssl rand -hex 32)" > "$authFile"
              )
              # --key-file imports over the local socket and prints a masked key.
              if ! headscale auth keys create tag:server --expiry 1h --key-file "$authFile" >/dev/null; then
                rm -f "$authFile"
                exit 1
              fi
            fi

            tailscale up \
              --login-server=${lib.escapeShellArg "http://${config.services.headscale.settings.listen_addr}"} \
              --advertise-tags=tag:server \
              --accept-dns=false \
              --accept-routes=false \
              --auth-key="file:''${authFile}" \
              --timeout=120s

            # The key is spent and useless; a failed up keeps it for the retry.
            rm -f "$authFile"
          '';
        };

        services.my.headscale = {
          title = "Headscale";
          description = "Connect your devices to the private network with Tailscale.";
          inherit port;
          domain = "headscale.peeraten.net";
          proxy = {
            enable = true;
            server = "caddy";
            # the control connection and DERP are streaming/websocket paths the
            # CRS breaks (same reason the knot skips the waf)
            waf = false;
          };
          oidc = {
            enable = true;
            # headscale builds <server_url>/oidc/callback
            redirectUris = [ "https://headscale.peeraten.net/oidc/callback" ];
            scopes = [
              "openid"
              "profile"
              "email"
            ];
            requirePkce = true;
            pkceChallengeMethod = "S256";
            # headscale's go-oidc client prefers HTTP basic auth for the token call
            tokenEndpointAuthMethod = "client_secret_basic";
          };
          monitor.healthPath = "/health";
          backup = {
            enable = true;
            paths = [ "/var/lib/headscale" ];
            systemd.unit = "headscale.service";
          };
        };
      };

    scrape =
      { config, ... }:
      [
        {
          name = "headscale";
          metricsPath = "/headscale/metrics";
          interval = "15s";
          scrapePort = 2019;
          hostIp = config.services.mesh.ip;
          inherit (config.networking) hostName;
        }
      ];
  };
}
