{ ... }:
{
  # One-way mirror of selected knot repos to GitHub (main and tags), driven by
  # the knot's event stream. See ./github-mirror.mts.
  den.aspects.services.tangled.github-mirror = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        name = "knot-github-mirror";
        # GitHub repo name = knot repo DID. The knot is read anonymously, so
        # private repos can't be mirrored.
        repos = {
          shinyflakes = "did:plc:lk54ifbmmdfkz6tyr7khjwqe";
          agents = "did:plc:jkp3avtqlcmthfs64bujtlsd";
          homepage = "did:plc:qzlseyaw64eoqki2pyxa6slh";
          buymeaspezi = "did:plc:rpyklz3jctd4ejlkak2pg6wb";
        };
      in
      {
        # Fine-grained GitHub token: Contents write on the repos above, plus
        # Workflows write once one of them has .github/workflows.
        sops.secrets.knotGithubMirrorToken.restartUnits = [ "${name}.service" ];

        systemd.services.${name} = {
          description = "Mirror knot repositories to GitHub";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network-online.target"
            "knot-rs.service"
          ];
          wants = [ "network-online.target" ];
          path = [ pkgs.git ];
          environment = {
            KNOT_URL = "http://${config.services.tangled.knot-rs.settings.server.listen_addr}";
            TARGET_URL = "https://github.com/Keyruu";
            REPOS = builtins.toJSON repos;
            GIT_TERMINAL_PROMPT = "0";
          };
          # Retries cover knot restarts and short GitHub outages; after about
          # half an hour of them the unit fails, which alerts.
          startLimitIntervalSec = 2 * 60 * 60;
          startLimitBurst = 30;
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.nodejs} ${./github-mirror.mts}";
            Restart = "always";
            RestartSec = "1min";
            # reconnects daily, in case the stream dies without closing
            RuntimeMaxSec = "1d";
            DynamicUser = true;
            LoadCredential = [ "github:${config.sops.secrets.knotGithubMirrorToken.path}" ];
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
