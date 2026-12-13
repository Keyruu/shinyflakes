{
  description = "Keyruu's shinyflakes";

  nixConfig = {
    extra-substituters = [
      "https://cache.numtide.com"
      "https://vicinae.cachix.org"
      "https://niri-epireyn.cachix.org"
      "https://nix-cache.duxlabs.dev"
    ];
    extra-trusted-public-keys = [
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      "vicinae.cachix.org-1:1kDrfienkGHPYbkpNj1mWTr7Fm1+zcenzgTizIcI3oc="
      "niri-epireyn.cachix.org-1:tlVyFN7CtsDT+ZcLPS+ekFWeT1X6X4OqvWqbBMyIzFA="
      "dux-1:lrBykuzHKu9F6WsCbK83C9/uOrfqUY1kflRZtrUcMF0="
    ];
  };

  # All inputs are pinned by tack: .tack/pins.toml, locked in .tack/pins.lock.json.
  # Enable after flake-self-attrs is active on all machines evaluating this flake.
  # inputs.self.submodules = true;

  outputs =
    { self, ... }:
    let
      # drop tack's bookkeeping attrs so input iteration (inputs', perInput) sees only pins
      pins = removeAttrs (import ./.tack) [
        "_meta"
        "_patched"
        "__functor"
      ];
      # flake-parts builds inputs' from self.inputs, which nix fills only from declared inputs
      inputs = pins // {
        self = self // {
          inputs = pins;
        };
      };
      flake = inputs.flake-parts.lib.mkFlake { inherit inputs; } (inputs.import-tree ./modules);
    in
    flake
    // {
      # pipeline host discovery (build.yml: setup job)
      # ciSkip hosts are built locally only, kept out of the CI matrix
      lib.hostMatrix.host =
        let
          ciSkip = [
            "powder"
          ];
        in
        builtins.filter (host: !builtins.elem host ciSkip) (builtins.attrNames flake.nixosConfigurations);
    };
}
