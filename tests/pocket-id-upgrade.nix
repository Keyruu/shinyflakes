# Migrate the real v2 SQLite database and OpenTofu state without network access.
{
  pkgs,
  inputs,
  self,
}:
let
  v2 = {
    key = "pocket-id-v2";
    imports = [ inputs.declarative-runtime.nixosModules.pocket-id ];
    services.pocket-id.settings.AUTO_CREATE_OIDC_CLIENT_SECRET = false;
  };
  v3 = {
    disabledModules = [ v2 ];
    imports = [ self.nixosModules.pocket-id ];
    services.pocket-id.settings.AUTO_CREATE_CLIENT_SECRET = false;
  };
in
pkgs.testers.runNixOSTest {
  name = "pocket-id-upgrade";
  nodes.machine =
    { lib, ... }:
    {
      imports = [ v2 ];
      virtualisation.memorySize = 2048;
      environment.etc = {
        "pocket-id-api".text = "hackme-hackme-hackme-api";
        "pocket-id-encryption".text = "SUeAyRRFZ1uf03ClOE+o++BVENSE/Ptb9YFRF2Sk+zM=";
        "books-client-secret".text = "hackme-hackme-hackme-client";
      };
      services.pocket-id = {
        enable = true;
        credentials = {
          STATIC_API_KEY = "/etc/pocket-id-api";
          ENCRYPTION_KEY = "/etc/pocket-id-encryption";
        };
        settings = {
          APP_URL = "http://localhost:1411";
          HOST = "127.0.0.1";
          UI_CONFIG_DISABLED = true;
          ANALYTICS_DISABLED = true;
          VERSION_CHECK_DISABLED = true;
        };
        runtime = {
          enable = true;
          group.readers.friendly_name = "Readers";
          user.alice = {
            email = "alice@example.test";
            email_verified = true;
            display_name = "Alice";
            is_admin = true;
            groups = [ "readers" ];
          };
          client.books = {
            name = "Books";
            client_id = "books";
            callback_urls = [ "https://books.example.test/callback" ];
            allowed_user_groups = [ "readers" ];
            client_secretFile = "/etc/books-client-secret";
            pkce_enabled = true;
          };
        };
      };
      specialisation.upgrade.configuration = v3;
      specialisation.removed.configuration = {
        imports = [ v3 ];
        services.pocket-id.runtime.user = lib.mkForce { };
      };
    };

  testScript = ''
    import json

    unit = "declarative-pocket-id.service"
    base = "http://127.0.0.1:1411"
    switch = "/run/booted-system/specialisation/{}/bin/switch-to-configuration test"

    def api(path):
        return json.loads(machine.succeed(
            f"curl -fsS -H 'X-API-Key: hackme-hackme-hackme-api' {base}/api/{path}"
        ))

    def keys():
        return {key["kid"] for key in json.loads(machine.succeed(
            f"curl -fsS {base}/.well-known/jwks.json"
        ))["keys"]}

    machine.wait_for_unit(unit)
    [alice] = api("users?search=alice")["data"]
    [group] = api("oidc/clients/books")["allowedUserGroups"]
    [secret] = api("oidc/clients/books/secrets")
    signing_keys = keys()
    assert signing_keys
    machine.succeed(switch.format("upgrade"))
    machine.wait_for_unit(unit)
    assert signing_keys <= keys()
    user = api("admin/users/" + alice["id"])
    assert user["isAdmin"] and user["emailVerified"] and not user["disabled"]
    assert [g["id"] for g in user["userGroups"]] == [group["id"]]
    client = api("admin/clients/books")
    assert client["pkceEnabled"] and client["isGroupRestricted"]
    assert [g["id"] for g in client["allowedUserGroups"]] == [group["id"]]
    assert [s["id"] for s in api("admin/clients/books/secrets")] == [secret["id"]]
    response = machine.succeed(
        f"curl -sS -u books:hackme-hackme-hackme-client -d grant_type=authorization_code "
        f"-d code=invalid -d redirect_uri=https://books.example.test/callback {base}/api/oidc/token"
    )
    assert json.loads(response)["error"] == "invalid_grant"
    machine.succeed(f"systemctl restart {unit}")
    machine.succeed(f"journalctl -u {unit} | grep '0 added, 0 changed, 0 destroyed'")
    machine.fail(switch.format("removed"))
    machine.succeed(f"journalctl -u {unit} | grep 'refusing a destructive'")
    assert api("admin/users/" + alice["id"])["isAdmin"]
  '';
}
