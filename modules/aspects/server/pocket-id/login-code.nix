{ den, ... }:
{
  den.aspects.server.pocket-id.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      server = config.services.pocket-id;
      invited = lib.filter (
        name:
        let
          user = server.runtime.user.${name};
        in
        den.people.${name}.pocketId.invite && !user.disabled && !user.is_admin
      ) (lib.attrNames den.people);

      # Sign-in links expire and must never be resources in persistent OpenTofu state.
      inherit (server.runtime) baseUrl tokenFile;
      appUrl = server.settings.APP_URL;
      loginCode = pkgs.writeShellApplication {
        name = "pocket-id-login-code";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          key=${lib.escapeShellArg tokenFile}
          invite=false
          if [[ ''${1-} == --invite ]]; then
            shift
            invite=true
            key="$CREDENTIALS_DIRECTORY/pocketid_api_token"
          fi
          if (( $# < 1 || $# > 2 )); then
            echo 'usage: pocket-id-login-code USER [TTL]' >&2
            exit 2
          fi

          request() {
            curl -fsS --noproxy '*' --max-time 15 -H @- "$@" <<<"X-API-Key: $(<"$key")"
          }

          users=${lib.escapeShellArg baseUrl}/api/admin/users
          page=1
          while true; do
            result=$(request -G --data-urlencode "search=$1" --data-urlencode "pagination[page]=$page" "$users")
            id=$(jq -r --arg name "$1" '.data[] | select(.username == $name and .disabled == false) | .id' <<<"$result")
            if [[ $id =~ ^[0-9a-f-]{36}$ ]]; then break; fi
            if (( page >= $(jq -er '.pagination.totalPages' <<<"$result") )); then
              echo 'No active Pocket ID user with that username' >&2
              exit 1
            fi
            ((page+=1))
          done

          # With self-service email login off, the UI requires the 12-character codes issued above 15m.
          if "$invite"; then
            [[ ! -e "invited-$id" ]] || exit 0
            request --json '{"ttl":"24h"}' "$users/$id/one-time-access-email"
            touch "invited-$id"
          else
            body=$(jq -nc --arg ttl "''${2:-20m}" '{ttl: $ttl}')
            token=$(request --json "$body" "$users/$id/one-time-access-token" | jq -er '.token')
            printf '%s/lc/%s\n' ${lib.escapeShellArg appUrl} "$token"
          fi
        '';
      };
    in
    {
      environment.systemPackages = [ loginCode ];
      systemd.services.declarative-pocket-id.postStart = lib.mkIf (invited != [ ]) ''
        set -eu
        cd ${lib.escapeShellArg server.dataDir}/declarative-terraform
        for username in ${lib.escapeShellArgs invited}; do
          ${lib.getExe loginCode} --invite "$username"
        done
      '';
    };
}
