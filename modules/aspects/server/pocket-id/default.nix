{ inputs, self, ... }:
let
  runtime = inputs.declarative-runtime;
in
{
  flake.nixosModules.pocket-id = runtime.nixosModules.pocket-id;
  perSystem =
    { pkgs, system, ... }:
    {
      checks.pocket-id = runtime.checks.${system}.pocket-id;
      checks.pocket-id-fleet = import ../../../../tests/pocket-id.nix { inherit pkgs inputs self; };
    };

  den.aspects.server.pocket-id.nixos =
    {
      config,
      pkgs,
      ...
    }:
    let
      secrets = config.sops.secrets;
      restart = [
        "pocket-id.service"
        "declarative-pocket-id.service"
      ];
    in
    {
      imports = [ runtime.nixosModules.pocket-id ];
      sops.secrets = {
        pocketIdEncryptionKey.restartUnits = restart;
        pocketIdStaticApiKey.restartUnits = restart;
        resendApiKey.restartUnits = restart;
      };
      services.pocket-id = {
        enable = true;
        credentials = {
          ENCRYPTION_KEY = secrets.pocketIdEncryptionKey.path;
          STATIC_API_KEY = secrets.pocketIdStaticApiKey.path;
          SMTP_PASSWORD = secrets.resendApiKey.path;
          # The NixOS settings option only accepts a boolean; true trusts every proxy.
          TRUST_PROXY = pkgs.writeText "pocket-id-local-proxy" "127.0.0.1";
        };
        settings = {
          HOST = "127.0.0.1";
          PORT = 1411;
          TRUSTED_PLATFORM = "CF-Connecting-IP";
          ANALYTICS_DISABLED = true;
          UI_CONFIG_DISABLED = true;
          HOME_PAGE_URL = "/settings/apps";
          AUTO_CREATE_OIDC_CLIENT_SECRET = false;
          ALLOW_USER_SIGNUPS = "disabled";
          # Matrix and Jellyfin trust the provisioned username when linking existing accounts.
          ALLOW_OWN_ACCOUNT_EDIT = false;
          EMAILS_VERIFIED = true;
          EMAIL_ONE_TIME_ACCESS_AS_ADMIN_ENABLED = true;
          EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED = false;
          SMTP_HOST = "smtp.resend.com";
          SMTP_PORT = 587;
          SMTP_TLS = "starttls";
          SMTP_USER = "resend";
          SMTP_FROM = "auth@lab.keyruu.de";
        };
      };
    };
}
