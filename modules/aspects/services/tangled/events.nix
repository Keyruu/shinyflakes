{ ... }:
{
  # Acts on the knot's event stream: mirrors selected repos to GitHub (main and
  # tags) and sends pull requests, issues and comments to Gotify. Each is a
  # handler in ./events/main.mts.
  den.aspects.services.tangled.events = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        name = "knot-events";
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
      in
      {
        # tangledGotifyToken belongs to the "Tangled" application in Gotify
        sops.secrets = lib.genAttrs (lib.attrValues mirrorTokens ++ [ "tangledGotifyToken" ]) (_: {
          restartUnits = [ "${name}.service" ];
        });

        systemd.services.${name} = {
          description = "Mirror to GitHub and notify on knot events";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network-online.target"
            "knot-rs.service"
          ];
          wants = [ "network-online.target" ];
          path = [ pkgs.git ];
          environment = {
            KNOT_URL = "http://${config.services.tangled.knot-rs.settings.server.listen_addr}";
            MIRROR_TARGET = "https://github.com";
            MIRROR_REPOS = builtins.toJSON mirrorRepos;
            GOTIFY_URL = "https://notify.keyruu.de";
            # no notifications about my own actions
            GOTIFY_IGNORE = builtins.toJSON config.services.tangled.knot-rs.settings.server.admins;
            GIT_TERMINAL_PROMPT = "0";
          };
          # Retries cover knot restarts and short GitHub or Gotify outages; after
          # about half an hour of them the unit fails, which alerts. Handlers
          # resume where they stopped, so nothing is lost meanwhile.
          startLimitIntervalSec = 2 * 60 * 60;
          startLimitBurst = 30;
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.nodejs} ${./events}/main.mts";
            Restart = "always";
            RestartSec = "1min";
            # reconnects daily, in case the stream dies without closing
            RuntimeMaxSec = "1d";
            DynamicUser = true;
            LoadCredential = [
              "gotify:${config.sops.secrets.tangledGotifyToken.path}"
            ]
            ++ lib.mapAttrsToList (
              owner: secret: "github-${owner}:${config.sops.secrets.${secret}.path}"
            ) mirrorTokens;
            StateDirectory = name;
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
      };
  };
}
