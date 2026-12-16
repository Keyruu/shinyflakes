# SOPS secrets

[`.sops.yaml`](../.sops.yaml) controls which age recipients can decrypt the
root [`secrets.yaml`](../secrets.yaml). To edit the file or rewrap its key,
run SOPS from the checkout with an identity that can already decrypt it.
Never commit private keys or decrypted secrets.

## Give a new host access

Use hybrid X25519 + ML-KEM-768 age identities. The [server role](../modules/aspects/roles/server.nix)
reads `/var/lib/sops-nix/key.txt` as root, independently of SSH. The
[workstation aspect](../modules/aspects/workstation/secrets.nix) reads
`~/.config/sops/age/keys.txt` for both NixOS and Home Manager. For a fresh
install, stage the identity under `/mnt` at the corresponding path before
activation. Keep identity files mode `0600` and back them up securely.

Generate a **different key on each machine** with age 1.3 or newer.
If the file already exists, run only the last command to print its recipient.
Reserve the `lucas` identity for recovery; keep it offline, not in every
workstation's key file.

**New server:**

```bash
sudo install -d -m 0700 /var/lib/sops-nix
sudo nix shell nixpkgs#age -c age-keygen -pq -o /var/lib/sops-nix/key.txt
sudo nix shell nixpkgs#age -c age-keygen -y /var/lib/sops-nix/key.txt
```

**New workstation** (as the workstation user):

```bash
install -d -m 0700 ~/.config/sops/age
nix shell nixpkgs#age -c age-keygen -pq -o ~/.config/sops/age/keys.txt
nix shell nixpkgs#age -c age-keygen -y ~/.config/sops/age/keys.txt
```

1. On a machine with access, add the complete **public** `age1pq1…` line to
   [`.sops.yaml`](../.sops.yaml) and reference it in the existing age group.
   The server anchors `sleipnir` and `highwind` refer to `shard` and `glass`,
   respectively. Every recipient in this group can decrypt the entire file.
2. Run `sops updatekeys secrets.yaml` from the checkout. For a new host,
   expect one addition and no removals.
3. Copy only the encrypted file to the new host. From its directory, run
   the appropriate test below. Require `OK` before activating. Commit
   `.sops.yaml` and `secrets.yaml` together.

   **Server:**

   ```bash
   sudo nix shell nixpkgs#sops -c env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt \
     sops decrypt secrets.yaml >/dev/null && echo OK
   ```

   **Workstation:**

   ```bash
   env -i PATH="$PATH" HOME=/var/empty SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt" \
     sops decrypt secrets.yaml >/dev/null && echo OK
   ```

## Replace or revoke a recipient

For a planned replacement, generate the new identity beside the old one.
Add its recipient and test with only the new key file before changing the
active identity. Keep a secure rollback copy of the old key and encrypted
files. When moving a server off SSH-derived identities, deploy the server
role and matching encrypted file in the same revision.

After removing a recipient from `.sops.yaml`, run `sops updatekeys secrets.yaml`
followed by `sops rotate -i secrets.yaml` with a remaining authorized identity.
The first command rewraps the data key; the second generates a fresh one.
Verify decryption before deploying. Rotation doesn't protect old Git history
or invalidate credentials exposed to a compromised device. Replace those
credentials at their issuers.

## Provision a Glass Tailnet enrollment key

If Glass loses its Tailscale state and the key is used or expired, run this
from the Shinyflakes root with access to SOPS:

```sh
nix run '.?submodules=1#hs-auth-key'
```

This replaces `glassTailnetAuthKey` in `secrets.yaml` without printing the key.
Commit the encrypted change and deploy the same revision to `shard` and `glass`.
Shard imports the new key automatically, and Glass retries enrollment. The
single-use key expires one hour after import. A Glass node that is already
enrolled does not need a new key just to reboot.

## Add a secret for a container

1. Run `sops secrets.yaml` and add a single key for the new value.
2. Declare the key in the service's NixOS aspect and render it into a SOPS
   template. For an environment file, point the container's
   `environmentFiles` at the template's `.path`. Put `restartUnits` on the
   template so changes restart the container:

   ```nix
   sops.secrets.mySecret = { };
   sops.templates."my-service.env" = {
     restartUnits = [ "my-service.service" ];
     content = ''
       SECRET=${config.sops.placeholder.mySecret}
     '';
   };
   ```

   Use the generated Quadlet unit name, including the stack prefix for a
   multi-container stack. See the [Forgejo aspect](../modules/aspects/services/forgejo.nix)
   for a template used as a mounted config file instead of an environment file.
