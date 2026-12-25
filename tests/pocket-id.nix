{
  pkgs,
  inputs,
  self,
  self',
}:
let
  inherit (pkgs) lib;
  person = name: {
    displayname = name;
    email = "${name}@example.test";
    service-access = [ "book-shelf" ];
  };
  # Apply the real invitation defaults without importing private identities.
  schema = import ../modules/entities/people.nix {
    inherit lib;
    den.schema.people = { };
    den.aspects = { };
  };
  den =
    (lib.evalModules {
      modules = [
        { inherit (schema) options; }
        {
          den.people = {
            alice = person "alice";
            owner = (person "owner") // {
              staticGroups = [ "admin" ];
            };
            former = (person "former") // {
              pocketId.disabled = true;
            };
            optedout = (person "optedout") // {
              pocketId.invite = false;
              service-access = [ ];
            };
          };
        }
      ];
    }).config.den;
  # Give the production class modules synthetic Den inputs instead of real fleet identities.
  aspect = path: (import path { inherit den inputs self; }).den.aspects.server.pocket-id.nixos;
  clients = [
    {
      name = "book-shelf";
      title = "Books";
      domain = "books.example.test";
      clientId = "books";
      allUsers = false;
      redirectUris = [ "https://books.example.test/callback" ];
      requirePkce = false;
      tokenEndpointAuthMethod = "client_secret_post";
    }
    {
      name = "status";
      title = "Service Status";
      domain = "status.example.test";
      clientId = "status";
      allUsers = true;
      redirectUris = [ "https://status.example.test/authorization-code/callback" ];
      requirePkce = true;
      tokenEndpointAuthMethod = null;
    }
  ];
  # Disposable keys, never use a real SOPS identity in a test derivation.
  fixture =
    pkgs.runCommand "pocket-id-test-secrets"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
        ];
      }
      ''
        mkdir "$out"
        age-keygen -o "$out/key"
        for version in old new rekey; do
          api=hackme-hackme-hackme-api
          client=hackme-hackme-hackme-new
          if [[ $version == old ]]; then client=hackme-hackme-hackme-old; fi
          if [[ $version == rekey ]]; then api=hackme-hackme-hackme-rotated; fi
          sops encrypt --age "$(age-keygen -y "$out/key")" --input-type yaml --output-type yaml /dev/stdin > "$out/$version.yaml" <<EOF
        pocketIdStaticApiKey: $api
        pocketIdEncryptionKey: SUeAyRRFZ1uf03ClOE+o++BVENSE/Ptb9YFRF2Sk+zM=
        booksClientSecret: $client
        statusClientSecret: hackme-hackme-hackme-status
        resendApiKey: hackme
        EOF
        done
      '';
in
pkgs.testers.runNixOSTest {
  name = "pocket-id-fleet";
  nodes.machine = { config, lib, ... }: {
    imports = [
      inputs.sops-nix.nixosModules.sops
      (aspect ../modules/aspects/server/pocket-id/default.nix)
      (aspect ../modules/aspects/server/pocket-id/provisioning.nix)
      (aspect ../modules/aspects/server/pocket-id/login-code.nix)
    ];
    _module.args.self' = self';
    _module.args.oidc-config = clients;
    assertions = [
      {
        assertion =
          let
            users = config.services.pocket-id.runtime.user;
          in
          users.optedout.groups == [ "status_users" ] && users.former.groups == [ ];
        message = "Shared OIDC access must include active users without grants and exclude disabled users.";
      }
    ];
    virtualisation.memorySize = 2048;
    sops = {
      age.keyFile = "/run/pocket-id-test-key";
      defaultSopsFile = "${fixture}/old.yaml";
      validateSopsFiles = false;
      useSystemdActivation = false;
    };
    system.activationScripts.testKey.text = ''
      install -m 0600 ${fixture}/key /run/pocket-id-test-key
    '';
    system.activationScripts.setupSecrets.deps = [ "testKey" ];
    specialisation.rotated.configuration.sops.defaultSopsFile = lib.mkForce "${fixture}/new.yaml";
    specialisation.rekey.configuration.sops.defaultSopsFile = lib.mkForce "${fixture}/rekey.yaml";
    specialisation.removed.configuration = {
      sops.defaultSopsFile = lib.mkForce "${fixture}/rekey.yaml";
      services.pocket-id.runtime.client = lib.mkForce { };
    };
    services.mailpit.instances.test = { };
    systemd.services.declarative-pocket-id.after = [ "mailpit-test.service" ];
    services.pocket-id.settings = {
      APP_URL = "http://localhost:1411";
      VERSION_CHECK_DISABLED = true;
      SMTP_HOST = lib.mkForce "127.0.0.1";
      SMTP_PORT = lib.mkForce 1025;
      SMTP_USER = lib.mkForce "";
      SMTP_TLS = lib.mkForce "none";
      SMTP_FROM = lib.mkForce "auth@example.test";
    };
    environment.systemPackages = [ pkgs.jq ];
  };

  testScript = ''
    import json

    unit = "declarative-pocket-id.service"
    machine.wait_for_unit(unit)
    api = "curl -fsS -H 'X-API-Key: hackme-hackme-hackme-api' http://127.0.0.1:1411/api/admin/"
    mail = "curl -fsS http://127.0.0.1:8025/api/v1/messages"
    machine.wait_until_succeeds(mail + " | jq -e '.total == 1'", timeout=30)
    messages = json.loads(machine.succeed(mail))["messages"]
    assert messages[0]["To"][0]["Address"] == "alice@example.test"
    settings = json.loads(machine.succeed(api + "application-configuration"))
    assert any(s["key"] == "emailLoginCodes" and s["value"] == "enabled" for s in settings)
    assert any(s["key"] == "emailLoginCodesForAdmins" and s["value"] == "false" for s in settings)
    assert any(s["key"] == "smtpEnabled" and s["value"] == "true" for s in settings)
    assert any(s["key"] == "emailsVerified" and s["value"] == "true" for s in settings)
    assert any(s["key"] == "homePageUrl" and s["value"] == "/settings/apps" for s in settings)
    [alice] = json.loads(machine.succeed(api + "users?search=alice"))["data"]
    assert alice["emailVerified"]
    client = json.loads(machine.succeed(api + "clients/books"))
    assert client["launchURL"] == "https://books.example.test"
    assert client["callbackURLs"] == ["https://books.example.test/callback"]
    assert not client["pkceEnabled"]
    status = json.loads(machine.succeed(api + "clients/status"))
    assert status["pkceEnabled"]
    assert status["isGroupRestricted"]
    assert [g["name"] for g in status["allowedUserGroups"]] == ["status_users"]
    assert client["isGroupRestricted"]
    assert [g["name"] for g in client["allowedUserGroups"]] == ["book_shelf_users"]
    machine.succeed("pocket-id-login-code owner | grep -Eq '^http://localhost:1411/lc/[[:alnum:]]{12}$'")
    machine.fail("pocket-id-login-code former")
    machine.fail("pocket-id-login-code nobody")

    # Pocket ID 3.3 sends excluded admins a notice instead of a login code.
    for name in ("owner", "alice"):
        body = json.dumps({"email": f"{name}@example.test"})
        machine.succeed(f"curl -fsS --json '{body}' http://127.0.0.1:1411/api/one-time-access-email")
    machine.wait_until_succeeds(mail + " | jq -e '.total == 3'", timeout=30)

    def auth(version):
        body = machine.succeed(
            f"curl -sS -d client_id=books -d client_secret=hackme-hackme-hackme-{version} "
            "-d grant_type=authorization_code -d code=invalid "
            "-d redirect_uri=https://books.example.test/callback http://127.0.0.1:1411/api/oidc/token"
        )
        return json.loads(body)["error"]

    assert auth("old") == "invalid_grant"
    machine.succeed("/run/current-system/specialisation/rotated/bin/switch-to-configuration test")
    machine.wait_for_unit(unit)
    assert auth("new") == "invalid_grant"
    assert auth("old") == "invalid_client"
    machine.succeed("/run/booted-system/specialisation/rekey/bin/switch-to-configuration test")
    machine.wait_for_unit(unit)
    machine.fail(api + "users")
    rotated_api = api.replace("hackme-api", "hackme-rotated")
    [updated] = json.loads(machine.succeed(rotated_api + "users?search=alice"))["data"]
    assert updated["id"] == alice["id"] and updated["emailVerified"]
    assert auth("new") == "invalid_grant"
    machine.succeed(f"systemctl restart {unit}")
    assert json.loads(machine.succeed(rotated_api + "clients/status")) == status
    messages = json.loads(machine.succeed(mail))["messages"]
    assert sorted(m["To"][0]["Address"] for m in messages) == ["alice@example.test"] * 2 + ["owner@example.test"]
    [notice] = [m for m in messages if m["To"][0]["Address"] == "owner@example.test"]
    assert notice["Subject"].startswith("Login code requested for ")
    machine.fail("/run/booted-system/specialisation/removed/bin/switch-to-configuration test")
    machine.succeed(f"journalctl -u {unit} | grep 'refusing a destructive'")
    assert json.loads(machine.succeed(rotated_api + "clients/status")) == status
    machine.fail(f"journalctl -u {unit} | grep -E 'hackme|/lc/'")
  '';
}
