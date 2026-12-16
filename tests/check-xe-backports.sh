#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
# Check the upgrade candidate, not powder's pinned and patched kernel.
src=$(nix build --no-link --print-out-paths --builders '' \
  '.?submodules=1#nixosConfigurations.powder.pkgs.linuxPackages_latest.kernel.src')
echo "Checking ${src##*/}"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
tar -xf "$src" -C "$work" --strip-components=1 --wildcards \
  '*/drivers/gpu/drm/drm_gpuvm.c' '*/drivers/gpu/drm/xe/xe_exec.c'

cd "$work/drivers/gpu/drm"
missing=0
if ! grep -Fq 'vm_exec->two_pass && drm_gpuvm_exec_pass_needs_split(' drm_gpuvm.c; then
  echo 'GPUVM two-pass locking not detected (bdb1dfac34bd).'
  missing=1
fi
if ! grep -Fq 'vm_exec.two_pass = true;' xe/xe_exec.c; then
  echo 'Xe two-pass enablement not detected (d420ec95e4b8).'
  missing=1
fi
if ((missing)); then
  echo 'Keep the current kernel and backports until both changes are verified.'
  exit 1
fi
echo 'Both changes detected. Test this kernel without the backports before switching.'
