{ inputs, ... }:
{
  den.aspects.glass.nixos =
    {
      config,
      lib,
      inputs',
      ...
    }:
    let
      inherit (config.sops) secrets;
      inherit (config.services) niks3;
    in
    {
      imports = [ inputs.niks3.nixosModules.niks3 ];

      services.niks3 = {
        enable = true;
        package = inputs'.niks3.packages.niks3;
        serverPackage = inputs'.niks3.packages.niks3-server;
        httpAddr = "127.0.0.1:5751";
        database.createLocally = true;
        nginx.enable = false;
        readProxy.enable = false;

        apiTokenFile = secrets.niks3ApiToken.path;
        signKeyFiles = [ "/run/credentials/niks3.service/cache-signing-key" ];
        s3 = {
          endpoint = "e1c020aa1f59e7dd11541054c6e712e3.r2.cloudflarestorage.com";
          bucket = "shinyflakes-package-cache";
          region = "auto";
          useSSL = true;
          bucketLookup = "path";
          accessKeyFile = secrets.niks3R2AccessKey.path;
          secretKeyFile = secrets.niks3R2SecretKey.path;
        };
        # Keep bucket lifecycle configuration out of the service's R2 permissions.
        abortIncompleteUploadsDays = 0;
        gc = {
          enable = true;
          schedule = "daily";
          olderThan = "720h";
        };
      };

      # Reuse the trusted signing key without changing the source file's permissions.
      systemd.services.niks3.serviceConfig.LoadCredential = [
        "cache-signing-key:${secrets.nixServeKey.path}"
      ];
      sops.secrets =
        lib.genAttrs
          [
            "niks3ApiToken"
            "niks3R2AccessKey"
            "niks3R2SecretKey"
          ]
          (_: {
            owner = niks3.user;
            mode = "0400";
            restartUnits = [ "niks3.service" ];
          })
        // {
          nixServeKey.restartUnits = [ "niks3.service" ];
        };
    };
}
