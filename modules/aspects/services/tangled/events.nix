{ ... }:
{
  # Services acting on the knot's event stream: knot-github-mirror mirrors
  # selected repos to GitHub (main and tags), knot-gotify sends pull requests,
  # issues and comments to Gotify. Each runs one handler of ./events/main.mts,
  # so one failing doesn't stop the other.
  den.aspects.services.tangled.events = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        # GitHub owner/name = knot repo DID. The knot is read anonymously, so
        # private repos can't be mirrored.
        mirrorRepos = {
          "Keyruu/shinyflakes" = "did:plc:lk54ifbmmdfkz6tyr7khjwqe";
          "Keyruu/agents" = "did:plc:jkp3avtqlcmthfs64bujtlsd";
          "Keyruu/homepage" = "did:plc:qzlseyaw64eoqki2pyxa6slh";
          "Keyruu/buymeaspezi" = "did:plc:rpyklz3jctd4ejlkak2pg6wb";
          "quacksterparty/quackster" = "did:plc:5ghmueq4jeovq4y54czh7zou";
          "quacksterparty/karaoke" = "did:plc:nyylnhwrv46sckao65zwcith";
        };
        # SOPS secret per GitHub owner: a fine-grained token only covers one.
        # Needs Contents write on the owner's repos above, plus Workflows write
        # once one of them has .github/workflows.
        mirrorTokens = {
          Keyruu = "knotGithubMirrorToken";
          quacksterparty = "quacksterGithubMirrorToken";
        };

        mkService =
          handler:
          {
            description,
            environment,
            credentials,
            path ? [ ],
          }:
          {
            inherit description path;
            wantedBy = [ "multi-user.target" ];
            after = [
              "network-online.target"
              "knot-rs.service"
            ];
            wants = [ "network-online.target" ];
            environment = {
              KNOT_URL = "http://${config.services.tangled.knot-rs.settings.server.listen_addr}";
            }
            // environment;
            # Retries cover knot restarts and short outages; after about half an
            # hour of them the unit fails, which alerts. It resumes where it
            # stopped, so nothing is lost meanwhile.
            startLimitIntervalSec = 2 * 60 * 60;
            startLimitBurst = 30;
            serviceConfig = {
              ExecStart = "${lib.getExe pkgs.nodejs} ${./events}/main.mts ${handler}";
              Restart = "always";
              RestartSec = "1min";
              # reconnects daily, in case the stream dies without closing
              RuntimeMaxSec = "1d";
              DynamicUser = true;
              LoadCredential = lib.mapAttrsToList (
                name: secret: "${name}:${config.sops.secrets.${secret}.path}"
              ) credentials;
              StateDirectory = "knot-${handler}";
              StateDirectoryMode = "0700";
              ProtectHome = true;
              ProtectKernelTunables = true;
              ProtectKernelModules = true;
              ProtectControlGroups = true;
              PrivateDevices = true;
              RestrictNamespaces = true;
              LockPersonality = true;
              CapabilityBoundingSet = "";
            };
          };
      in
      {
        sops.secrets =
          lib.genAttrs (lib.attrValues mirrorTokens) (_: {
            restartUnits = [ "knot-github-mirror.service" ];
          })
          // {
            # token of the "Tangled" application in Gotify
            tangledGotifyToken.restartUnits = [ "knot-gotify.service" ];
          };

        systemd.services = {
          knot-github-mirror = mkService "github-mirror" {
            description = "Mirror knot repositories to GitHub";
            path = [ pkgs.git ];
            environment = {
              MIRROR_TARGET = "https://github.com";
              MIRROR_REPOS = builtins.toJSON mirrorRepos;
              GIT_TERMINAL_PROMPT = "0";
            };
            credentials = lib.mapAttrs' (owner: lib.nameValuePair "github-${owner}") mirrorTokens;
          };

          knot-gotify = mkService "gotify" {
            description = "Send knot activity to Gotify";
            environment = {
              GOTIFY_URL = "https://notify.keyruu.de";
              # no notifications about my own actions
              GOTIFY_IGNORE = builtins.toJSON config.services.tangled.knot-rs.settings.server.admins;
            };
            credentials.gotify = "tangledGotifyToken";
          };
        };
      };
  };
}
