# The pinned declarative-runtime pairing targets Pocket ID 2. Keep its state layout,
# secret handling and destroy guard while using the v3 schema and admin API.
runtime:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  server = config.services.pocket-id;
  cfg = server.runtime;
  genlib = import "${runtime}/modules/lib" { inherit pkgs; };
  tfSchema = import "${runtime}/modules/lib/tf-schema.nix" {
    inherit pkgs;
    inherit (runtime.inputs) nix-tf-schema;
  };
  provider = import ../../../../packages/terraform-provider-pocketid.nix { inherit pkgs; };
  providerSource = "pocket-id/pocketid";
  runtimePrefix = "services.pocket-id.runtime";
  tokenVar = "pocketid_api_token";
  groupRef = {
    targets = [
      {
        type = "group";
        field = "id";
      }
    ];
    managedOnly = true;
  };
  generated = tfSchema.mkResourceTypes {
    inherit provider runtimePrefix;
    schema = builtins.fromJSON (builtins.readFile ./_provider/provider-schema.json);
    source = providerSource;
    resources = {
      group = { };
      user = {
        nameAttr = "username";
        refs.groups = groupRef;
      };
      client.refs.allowed_user_groups = groupRef;
    };
    unsupported = {
      api = "The fleet registers OIDC clients, not resource servers.";
      api_client_access = "No managed resource servers.";
      application_config = "Server settings are already configured by services.pocket-id.settings.";
      claim_mapping_policy = "Clients use Pocket ID's built-in claim mapping policy.";
      custom_scope = "No custom scopes are needed for the fleet's OIDC clients.";
      ldap_sync = "A sync is an imperative action, not persistent desired state.";
      one_time_access_token = "Expiring sign-in links must not be persisted in state.";
      scim_service_provider = "SCIM provisioning needs separate downstream service and credential tests.";
    };
  };
  render = genlib.mkTfConfig {
    inherit (generated) resourceTypes;
    inherit runtimePrefix providerSource tokenVar;
    providerName = "pocketid";
    providerVersion = provider.version;
    providerBlock = cfg: {
      base_url = cfg.baseUrl;
      api_token = "\${var.${tokenVar}}";
    };
  };
  tf = render cfg;
  tofu = pkgs.opentofu.withPlugins (_: [ provider ]);
  # prevent_destroy in a resource disappears when that resource leaves the config.
  # Check the saved plan instead, and never re-plan between the check and apply.
  guarded = pkgs.writeShellScriptBin "tofu" ''
    set -euo pipefail
    if [[ $1 != apply ]]; then
      exec ${tofu}/bin/tofu "$@"
    fi
    plan=$(mktemp "$RUNTIME_DIRECTORY/plan.XXXXXXXX")
    trap 'rm -f "$plan"' EXIT
    ${tofu}/bin/tofu plan -no-color -input=false -out="$plan" >/dev/null
    if ! ${tofu}/bin/tofu show -json "$plan" | ${pkgs.jq}/bin/jq -e '
      .resource_changes | all(.[]; .change.actions | index("delete") == null)
    ' >/dev/null; then
      echo 'Pocket ID: refusing a destructive or unreadable plan; disable users instead of removing them.' >&2
      exit 1
    fi
    ${tofu}/bin/tofu apply -no-color -input=false "$plan"
  '';
in
{
  options.services.pocket-id.runtime = {
    enable = lib.mkEnableOption "OpenTofu reconciliation of Pocket ID groups, users and OIDC clients";
    baseUrl = mkOption {
      type = types.str;
      default = "http://127.0.0.1:${toString (server.settings.PORT or 1411)}";
      defaultText = lib.literalExpression ''"http://127.0.0.1:''${toString (config.services.pocket-id.settings.PORT or 1411)}"'';
      description = "Local Pocket ID API base URL, without a trailing slash.";
    };
    tokenFile = mkOption {
      type = types.externalPath;
      default = server.credentials.STATIC_API_KEY;
      defaultText = lib.literalExpression "config.services.pocket-id.credentials.STATIC_API_KEY";
      description = "Host file containing the admin API token, loaded via systemd credentials.";
    };
    preventDestroy = mkOption {
      type = types.bool;
      default = true;
      description = "Fail the entire reconciliation if the plan includes any deletion or replacement.";
    };
  }
  // genlib.resourceOptions generated.resourceTypes;

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = server.enable;
        message = "services.pocket-id.runtime requires services.pocket-id.enable.";
      }
      {
        assertion = lib.all (c: c.client_secret == null && c.client_secret_wo == null) (lib.attrValues cfg.client);
        message = "Use client_secretFile, never a literal Pocket ID client_secret in the Nix store.";
      }
      {
        assertion = lib.all types.externalPath.check (lib.attrValues tf.credentials);
        message = "Pocket ID credential files must be absolute runtime paths outside the Nix store.";
      }
    ];
    systemd.services.declarative-pocket-id = lib.mkMerge [
      (genlib.mkReconcileService {
        name = "declarative-pocket-id";
        tfConfig = tf.config;
        inherit (tf) credentials;
        inherit (cfg) tokenFile;
        inherit tokenVar;
        inherit (server) user group;
        stateDir = server.dataDir;
        afterUnits = [ "pocket-id.service" ];
        healthUrl = "${cfg.baseUrl}/healthz";
        executor = if cfg.preventDestroy then guarded else tofu;
      })
      {
        # A saved plan contains input variables, including the admin token.
        serviceConfig.RuntimeDirectory = "declarative-pocket-id";
        serviceConfig.RuntimeDirectoryMode = "0700";
        # Also reapply when the service comes back after a backup.
        wantedBy = [ "pocket-id.service" ];
        partOf = [ "pocket-id.service" ];
      }
    ];
  };
}
