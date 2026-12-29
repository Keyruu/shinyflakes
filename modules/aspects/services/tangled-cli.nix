{ inputs, ... }:
{
  # Rebuild the update services with the faster tangled-cli build. The
  # upstream release profile's fat LTO makes the CLI compile silently past
  # CI's build timeout.
  den.aspects.services.shinyflakes-update.nixos =
    {
      lib,
      pkgs,
      self',
      ...
    }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      patchedInputs = inputs // {
        tangled = inputs.tangled // {
          packages = inputs.tangled.packages // {
            ${system} = inputs.tangled.packages.${system} // {
              cli = self'.packages.tangled-cli;
            };
          };
        };
      };
      shinyflakes-update = import ../../../packages/shinyflakes-update/package.nix {
        inherit pkgs;
        inputs = patchedInputs;
      };
      shinyflakes-update-agent = import ../../../packages/shinyflakes-update-agent.nix {
        inherit pkgs;
        inputs = patchedInputs;
      };
      remote = "ssh://git@knot.lab.keyruu.de:2222/keyruu.de/shinyflakes";
      botHandle = "ci-bot.keyruu.de";
      run = pkgs.writeShellApplication {
        name = "shinyflakes-update-run";
        runtimeInputs = [
          pkgs.git
          pkgs.openssh
          self'.packages.tangled-cli
          shinyflakes-update
        ];
        text = ''
          repo="$STATE_DIRECTORY/repo"
          if [ ! -d "$repo/.git" ]; then
            git clone --quiet ${remote} "$repo"
          fi
          GH_TOKEN=$(cat "$CREDENTIALS_DIRECTORY/github")
          GITHUB_TOKEN=$GH_TOKEN
          export GH_TOKEN GITHUB_TOKEN
          if ! TANGLED_PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/tangled") \
            tangled auth login ${botHandle}; then
            echo "tangled login as ${botHandle} failed" >&2
          fi
          exec shinyflakes-update --repo "$repo" --allow-dirty
        '';
      };
      agentRun = pkgs.writeShellApplication {
        name = "shinyflakes-update-agent-run";
        runtimeInputs = [
          pkgs.git
          pkgs.openssh
          self'.packages.tangled-cli
          shinyflakes-update-agent
        ];
        text = ''
          repo="$STATE_DIRECTORY/repo"
          if [ ! -d "$repo/.git" ]; then
            git clone --quiet ${remote} "$repo"
          fi
          TANGLED_PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/tangled") tangled auth login ${botHandle}
          GITHUB_TOKEN=$(cat "$CREDENTIALS_DIRECTORY/github")
          OPENCODE_API_KEY=$(cat "$CREDENTIALS_DIRECTORY/opencode")
          export GITHUB_TOKEN OPENCODE_API_KEY
          exec shinyflakes-update-agent --repo "$repo" --state "$STATE_DIRECTORY/state.json"
        '';
      };
    in
    {
      systemd.services.shinyflakes-update.serviceConfig.ExecStart = lib.mkForce "${run}/bin/shinyflakes-update-run";
      systemd.services.shinyflakes-update-agent.serviceConfig.ExecStart = lib.mkForce "${agentRun}/bin/shinyflakes-update-agent-run";
    };
}
