# People entity schema — shared identity for Headscale and SSO.
#
# Per-person data lives in modules/aspects/private/people.nix (devices, email, staticGroups,
# service-access). Auto-imported by `inputs.import-tree ./modules` in flake.nix.
{ lib, den, ... }:
let
  deviceType = lib.types.submodule {
    options = {
      ip = lib.mkOption {
        type = lib.types.str;
        example = "10.67.0.2";
      };
      lanIp = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "The device's static LAN address, distinct from its mesh IP.";
      };
      publicKey = lib.mkOption {
        type = lib.types.str;
        example = "nDCk5Y9nEaoV51hLDGCjzlRyglAx/UcH9v1W9F9/imw=";
      };
    };
  };

  peopleType = lib.types.submodule (
    { name, ... }: {
      freeformType = lib.types.attrsOf lib.types.anything;
      imports = [ den.schema.people ];

      options = {
        name = lib.mkOption {
          type = lib.types.str;
          default = name;
        };
        aspect = lib.mkOption {
          type = lib.types.raw;
          default = if den.aspects ? ${name} then den.aspects.${name} else { };
          defaultText = "den.aspects.<name>";
          description = "Aspect that configures this person. Defaults to den.aspects.<name> if defined.";
        };
        email = lib.mkOption {
          type = lib.types.str;
          description = "Administrator-managed email, provisioned as verified in Pocket ID.";
        };
        displayname = lib.mkOption {
          type = lib.types.str;
        };
        pocketId = {
          disabled = lib.mkEnableOption "keeping this Pocket ID account disabled without deleting it";
          invite = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Send one 24-hour Pocket ID invitation per active non-admin account. Set false to opt out.";
          };
        };
        staticGroups = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "admin" ];
          description = "Pocket ID groups for active accounts, in addition to groups derived from service access.";
        };
        canAccess = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [
            "home"
            "nas"
          ];
          description = "Named networks (from `services.mesh.networks`) this person's devices may reach.";
        };
        devices = lib.mkOption {
          type = lib.types.attrsOf deviceType;
          default = { };
          description = "Static server addresses and WireGuard keys, not tailnet clients.";
        };
        service-access = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [
            "immich"
            "karakeep"
          ];
          description = "Service names this person is granted access to (matches services.my.<name>). Used by SSO and private nginx access checks.";
        };
      };
    }
  );
in
{
  options.den.people = lib.mkOption {
    type = lib.types.attrsOf peopleType;
    default = { };
    description = "People registry — identity and grants for Headscale and SSO.";
  };

  config.den.schema.people.isEntity = true;
}
