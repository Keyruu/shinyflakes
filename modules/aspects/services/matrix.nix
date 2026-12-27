{ config, lib, ... }:
let
  domain = "matrix.peeraten.net";
  port = 8008;
  matrixRtcDomain = "matrix-rtc.peeraten.net";
in
{
  den.aspects.services.matrix = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.matrix;
      in
      {
        sops.secrets = {
          matrixClientSecret = { };
          macaroonSecretKey = { };
          lkJwtAsToken = { };
          lkJwtHsToken = { };
        };
        sops.templates = {
          "lk-jwt-registration.yaml" = {
            restartUnits = [
              "matrix-synapse.service"
              "matrix-livekit-jwt.service"
            ];
            owner = "matrix";
            group = "matrix";
            mode = "0440";
            content = # yaml
              ''
                id: "livekit-jwt"
                as_token: "${config.sops.placeholder.lkJwtAsToken}"
                hs_token: "${config.sops.placeholder.lkJwtHsToken}"
                sender_localpart: "_livekit_jwt"
                namespaces:
                  users:
                    - exclusive: false
                      regex: ".*"
                # Route MatrixRTC requests without delivering room events to the JWT service.
                url: null
                io.element.msc4502.scopes: ["urn:matrix:client:io.element.msc4502:rooms:is_joined"]
                io.element.msc4512.proxy_prefix: "rtc/livekit"
                io.element.msc4512.proxy_url: "http://matrix-livekit-jwt:8080"
              '';
          };
          "lk-jwt.env" = {
            restartUnits = [ "matrix-livekit-jwt.service" ];
            owner = "matrix";
            group = "matrix";
            mode = "0440";
            content = # sh
              ''
                LIVEKIT_SECRET=${config.sops.placeholder.livekitApiKey}
              '';
          };
          "homeserver.yaml" = {
            restartUnits = [ "matrix-synapse.service" ];
            mode = "0440";
            owner = "matrix";
            group = "matrix";
            content = ''
              server_name: ${domain}
              public_baseurl: https://${domain}
              pid_file: /data/homeserver.pid

              # Sable (and other clients that gate calls on the
              # well-known) reads `org.matrix.msc4143.rtc_foci` here
              # instead of from /rtc/transports. Use the deprecated
              # `livekit_service_url` field — that's what Sable's
              # livekitSupport() in src/app/hooks/useLivekitSupport.ts
              # actually checks.
              extra_well_known_client_content:
                org.matrix.msc4143.rtc_foci:
                  - type: livekit
                    livekit_service_url: https://${matrixRtcDomain}
              listeners:
                - port: 8008
                  tls: false
                  type: http
                  x_forwarded: true
                  resources:
                    - names: [client, federation]
                      compress: false

              database:
                name: sqlite3
                args:
                  database: /data/homeserver.db

              media_store_path: /data/media_store
              uploads_path: /data/uploads
              max_upload_size: 20000000
              url_preview_enabled: false
              enable_registration: false
              enable_registration_without_verification: false
              report_stats: false
              trusted_key_servers:
                - server_name: matrix.org
              suppress_key_server_warning: true

              signing_key_path: /data/etc/signing.key

              macaroon_secret_key: ${config.sops.placeholder.macaroonSecretKey}

              oidc_providers:
                - idp_id: pocketid
                  idp_name: Pocket ID
                  issuer: https://id.peeraten.net
                  client_id: matrix
                  client_secret: ${config.sops.placeholder.matrixClientSecret}
                  scopes:
                    - openid
                    - profile
                    - email
                    - groups
                  # Match existing Matrix IDs only; never register a new account on a mismatch.
                  allow_existing_users: true
                  enable_registration: false
                  user_mapping_provider:
                    config:
                      subject_template: "{{ user.sub }}"
                      localpart_template: "{{ user.preferred_username }}"
                      display_name_template: "{{ user.name }}"
                      email_template: "{{ user.email }}"

              turn_shared_secret: ${config.sops.placeholder.turnSecret}
              turn_uri:
                - turn:turn.peeraten.net:3478?transport=udp
                - turn:turn.peeraten.net:3478?transport=tcp
                - turns:turn.peeraten.net:5349?transport=tcp
              turn_user_lifetime: 86400000
              turn_allow_guests: false

              experimental_features:
                msc4143_enabled: true
                msc4502_enabled: true
                msc4512_enabled: true

              # Let MatrixRTC clients delegate a leave when they disconnect abruptly.
              max_event_delay_duration: 1h

              matrix_rtc:
                advertise_msc4195_stable: true
                transports:
                  - type: m.livekit
                    url: wss://livekit.peeraten.net
                  - type: livekit
                    url: wss://livekit.peeraten.net
                    livekit_service_url: https://${matrixRtcDomain}

              app_service_config_files:
                - /data/lk-jwt-registration.yaml

              federation_ip_range_whitelist:
                - 127.0.0.1/8
                - 10.0.0.0/8
                - 172.16.0.0/12
                - 192.168.0.0/16
                - 100.64.0.0/10
                - ::1/128
                - fc00::/7
                - fe80::/10
            '';
          };
        };

        networking.firewall.allowedTCPPorts = [ 8448 ];

        services.my.matrix = {
          inherit port;
          inherit domain;
          title = "Matrix";
          description = "Chat in private messages and group rooms with a Matrix app.";
          monitor.healthPath = "/_matrix/client/versions";
          proxy.enable = false;
          backup.enable = true;
          oidc = {
            enable = true;
            clientId = "matrix";
            redirectUris = [ "https://${domain}/_synapse/client/oidc/callback" ];
            scopes = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
          };
          stack = {
            enable = true;
            user = {
              enable = true;
              uid = 991;
              gid = 991;
            };
            directories = [
              "data"
              "data/etc"
              "data/media_store"
              "data/uploads"
            ];
            security.enable = true;
            network.enable = true;

            containers = {
              synapse = {
                containerConfig = {
                  image = "docker.io/matrixdotorg/synapse:v1.167.1";
                  user = "991:991";
                  publishPorts = [ "127.0.0.1:${toString port}:8008" ];
                  volumes = [
                    "${my.stack.path}/data:/data"
                    "/etc/stacks/matrix/resolv.conf:/etc/resolv.conf:ro"
                    "${config.sops.templates."homeserver.yaml".path}:/data/homeserver.yaml:ro"
                    "${config.sops.templates."lk-jwt-registration.yaml".path}:/data/lk-jwt-registration.yaml:ro"
                  ];
                  environments = {
                    SYNAPSE_CONFIG_PATH = "/data/homeserver.yaml";
                  };
                  healthCmd = "curl --fail --silent --output /dev/null http://localhost:8008/_matrix/client/versions || exit 1";
                  healthInterval = "30s";
                  healthTimeout = "10s";
                  healthRetries = 3;
                  healthStartPeriod = "30s";
                };
              };

              livekit-jwt = {
                containerConfig = {
                  # update: changelog=element-hq/lk-jwt-service
                  image = "ghcr.io/element-hq/lk-jwt-service:0.11.0";
                  user = "991:991";
                  publishPorts = [ "127.0.0.1:8089:8080" ];
                  volumes = [
                    "${config.sops.templates."lk-jwt-registration.yaml".path}:/registration.yaml:ro"
                  ];
                  environments = {
                    LIVEKIT_AS_REGISTRATION_FILE = "/registration.yaml";
                    LIVEKIT_CS_API_URL_OVERRIDES = "${domain}=http://matrix-synapse:8008";
                    LIVEKIT_HS_SERVER_NAME = domain;
                    LIVEKIT_JWT_BIND = "0.0.0.0:8080";
                    LIVEKIT_KEY = "livekit";
                    LIVEKIT_URL = "wss://livekit.peeraten.net";
                    RUST_LOG = "info";
                  };
                  environmentFiles = [ config.sops.templates."lk-jwt.env".path ];
                };
              };
            };
          };
        };

        services.caddy.virtualHosts = {
          "${domain}" = {
            extraConfig = ''
              reverse_proxy http://127.0.0.1:${toString port} {
                header_up X-Forwarded-For {remote_host}
                header_up X-Forwarded-Proto https
              }
            '';
          };
          "https://${domain}:8448" = {
            listenAddresses = [ ":8448" ];
            extraConfig = ''
              reverse_proxy http://127.0.0.1:${toString port} {
                header_up X-Forwarded-For {remote_host}
                header_up X-Forwarded-Proto https
              }
            '';
          };
          "${matrixRtcDomain}" = {
            extraConfig = ''
              reverse_proxy http://127.0.0.1:8089
            '';
          };
        };

        environment.etc."stacks/matrix/resolv.conf".text = ''
          nameserver 1.0.0.1
          nameserver 1.1.1.1
        '';

      };
  };
}
