{ ... }:
{
  # Local decision model for pi's tool-guardian. Runs on the iGPU via Vulkan:
  # ~120ms per command vs ~4s on CPU (BLAS prompt processing is the bottleneck).
  den.aspects.workstation.guard-model.nixos =
    { lib, pkgs, ... }:
    let
      port = 9931;
      # Router mode (no --model) is what pi's llama.cpp provider expects; the
      # router downloads the preset's model into LLAMA_CACHE on first use.
      preset = pkgs.writeText "guard-models.ini" ''
        [vllm-d3-lite]
        hf-repo = ggml-org/vllm-d3-lite-GGUF:Q8_0
        n-gpu-layers = 99
        ctx-size = 4096
        load-on-startup = true
      '';
    in
    {
      services.llama-cpp = {
        enable = true;
        package = pkgs.llama-cpp-vulkan;
        settings = {
          inherit port;
          models-preset = preset;
          models-max = 1;
        };
      };

      systemd.services.llama-cpp.serviceConfig = {
        # Vulkan needs /dev/dri/renderD*, and shader compilation needs W+X memory.
        SupplementaryGroups = [ "render" ];
        PrivateUsers = lib.mkForce false;
        MemoryDenyWriteExecute = lib.mkForce false;
        # Hugging Face may be briefly unreachable on boot; the module default of 300s is too long.
        RestartSec = lib.mkForce 10;
      };

      # Pi reads these: the router URL replaces `/login llama.cpp`, and the
      # guard picks this model instead of the first available classifier.
      environment.variables = {
        LLAMA_BASE_URL = "http://127.0.0.1:${toString port}";
        PI_GUARD_MODEL = "llama.cpp/vllm-d3-lite";
      };
    };
}
