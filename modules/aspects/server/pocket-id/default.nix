{ inputs, self, ... }:
let
  runtime = import ./_runtime.nix inputs.declarative-runtime;
in
{
  flake.nixosModules.pocket-id =
    { pkgs, lib, ... }:
    {
      imports = [ runtime ];
      services.pocket-id.package =
        lib.mkDefault
          self.packages.${pkgs.stdenv.hostPlatform.system}.pocket-id;
    };
  perSystem =
    { pkgs, self', ... }:
    {
      checks.pocket-id = import ../../../../tests/pocket-id-upgrade.nix { inherit pkgs inputs self; };
      checks.pocket-id-fleet = import ../../../../tests/pocket-id.nix {
        inherit
          pkgs
          inputs
          self
          self'
          ;
      };
    };

  den.aspects.server.pocket-id.nixos =
    {
      config,
      pkgs,
      self',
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
      imports = [ runtime ];
      sops.secrets = {
        pocketIdEncryptionKey.restartUnits = restart;
        pocketIdStaticApiKey.restartUnits = restart;
        resendApiKey.restartUnits = restart;
      };
      services.pocket-id = {
        enable = true;
        package = self'.packages.pocket-id;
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
          AUTO_CREATE_CLIENT_SECRET = false;
          ALLOW_USER_SIGNUPS = "disabled";
          # Matrix and Jellyfin trust the provisioned username when linking existing accounts.
          ALLOW_OWN_ACCOUNT_EDIT = false;
          EMAILS_VERIFIED = true;
          EMAIL_LOGIN_CODES = "enabled";
          EMAIL_LOGIN_CODES_FOR_ADMINS = false;
          SMTP_ENABLED = true;
          SMTP_HOST = "smtp.resend.com";
          SMTP_PORT = 587;
          SMTP_TLS = "starttls";
          SMTP_USER = "resend";
          SMTP_FROM = "auth@lab.keyruu.de";
        };
      };
    };
}
