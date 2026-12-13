{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "hs-auth-key";
  runtimeInputs = with pkgs; [ openssl sops ];
  text = ''
    if (( $# != 0 )) || [[ ! -f .sops.yaml || ! -f secrets.yaml ]]; then
      echo "Run hs-auth-key without arguments from the Shinyflakes root." >&2
      exit 2
    fi

    # An inherited xtrace must not log the key before it reaches SOPS.
    set +x
    prefix=$(openssl rand -hex 6)
    secret=$(openssl rand -hex 32)
    printf '"hskey-auth-%s-%s"\n' "$prefix" "$secret" |
      sops set --value-stdin secrets.yaml '["glassTailnetAuthKey"]'

    echo "Updated glassTailnetAuthKey in secrets.yaml. Deploy the encrypted change to shard and glass."
  '';
}
