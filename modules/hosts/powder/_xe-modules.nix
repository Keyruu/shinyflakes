# Keep Xe buffer restores from blocking Niri without rebuilding the kernel.
# Retire these backports when tests/check-xe-backports.sh finds both fixes.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.boot.kernelPackages) kernel;
  dir = "lib/modules/${kernel.modDirVersion}";
  modules = pkgs.stdenv.mkDerivation {
    pname = "powder-xe-modules";
    inherit (kernel) version src;
    patches = kernel.patches ++ [
      (pkgs.fetchurl {
        name = "bdb1dfac34bd.patch";
        url = "https://gitlab.freedesktop.org/drm/kernel/-/commit/bdb1dfac34bd8171cb613cbf787b1685d8c3fe77.diff";
        hash = "sha256-Uad62mMwtWVUf10sRK3U8r4WRhUy8h5EOp+mMmzeLZk=";
      })
      (pkgs.fetchurl {
        name = "d420ec95e4b8.patch";
        url = "https://gitlab.freedesktop.org/drm/kernel/-/commit/d420ec95e4b8da12991b5dc467c21bc583f217e8.diff";
        hash = "sha256-yP6KDNs097bmd38gcQy+nHhxhD1zlUFqNFw7miM9mc8=";
      })
    ];
    nativeBuildInputs = kernel.moduleBuildDependencies ++ [ pkgs.kmod ];
    makeFlags = kernel.commonMakeFlags;
    __structuredAttrs = true;
    dontStrip = true;

    buildPhase = ''
      # Kbuild needs the patched headers and i915 display sources, but the cached
      # kernel already supplies the generated headers, host tools and vmlinux.
      patchShebangs scripts
      cp -rs ${kernel.dev}/${dir}/build "$TMPDIR/obj"
      chmod -R u+w "$TMPDIR/obj"
      # modpost must resolve these exports from our modules, not the originals.
      sed -i -E '/\sdrivers\/gpu\/drm\/(drm_gpuvm|xe\/xe)\s/d' "$TMPDIR/obj/Module.symvers"
      # Nouveau embeds drm_gpuvm too. Build all consumers against the same ABI.
      echo 'obj-m := gpu/drm/drm_gpuvm.o gpu/drm/xe/ gpu/drm/nouveau/ vfio/pci/xe/' > drivers/Kbuild
      # The Nouveau Kbuild also selects two unrelated I2C encoders.
      makeFlags+=(O="$TMPDIR/obj" M="$PWD/drivers" CONFIG_DRM_NOUVEAU_CH7006= CONFIG_DRM_NOUVEAU_SIL164=)
      make -j"$NIX_BUILD_CORES" "''${makeFlags[@]}" modules
    '';

    installPhase = ''
      make "''${makeFlags[@]}" INSTALL_MOD_PATH="$out" INSTALL_MOD_DIR=kernel/drivers \
        INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
      cd "$out/${dir}"
      stock=${kernel.modules}/${dir}
      # Refuse to mix ABIs if a kernel update adds another GPUVM or Xe consumer.
      find kernel -type f -name '*.ko.xz' | sort > "$TMPDIR/rebuilt"
      diff -u <(awk -F: '/\/(drm_gpuvm|xe)\.ko\./ {print $1}' "$stock/modules.dep" | sort) "$TMPDIR/rebuilt"

      # Replace modules at their original paths so the initrd and modprobe agree.
      cp -rs --update=none "$stock/kernel" .
      cp --no-preserve=mode "$stock"/modules.{builtin,builtin.modinfo,order,cer} .
      # Keep each fixed-size kmodigest certificate in its original modules.order slot.
      count=$(wc -l < modules.order)
      while read -r file; do
        mod=''${file%.xz}
        line=$(grep -nFx "$mod" modules.order)
        line=''${line%%:*}
        size=$(stat -c %s "$mod.cer")
        test "$(stat -c %s modules.cer)" -eq "$((count * size))"
        dd if="$mod.cer" of=modules.cer bs="$size" seek="$((line - 1))" conv=notrunc status=none
      done < "$TMPDIR/rebuilt"
      depmod -b "$out" ${kernel.modDirVersion}
    '';
  };
in
{
  # Replace the stock tree rather than adding duplicate drivers via extraModulePackages.
  system.modulesTree = lib.mkForce ([ modules ] ++ config.boot.extraModulePackages);
}
