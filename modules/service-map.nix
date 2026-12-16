{ inputs, lib, ... }:
{
  perSystem =
    { pkgs, system, ... }:
    lib.mkIf (system == "x86_64-linux") {
      packages.service-map =
        let
          src = ../docs/likec4;
          sourceBase = "https://git.keyruu.de/lucas/shinyflakes/src/branch/main";
          icons = pkgs.callPackage (src + "/icons.nix") { };
          symbols = {
            karaoke = "mic";
            liwan = "bar-chart";
            livekit = "camera-video";
            norish = "egg-fried";
            tangled-knot = "git";
            tangled-spindle = "code-slash";
            turn = "broadcast";
          };
          serviceIcon =
            name:
            if icons.images ? ${name} then
              "./icons/${icons.images.${name}.name}"
            else
              "bootstrap:${symbols.${name} or "app-indicator"}";
          renderer = pkgs.importNpmLock.buildNodeModules {
            npmRoot = src;
            inherit (pkgs) nodejs;
          };
          inherit (inputs.self) nixosConfigurations;
          hosts = { inherit (nixosConfigurations) glass shard; };
          lines = f: attrs: lib.concatStringsSep "\n" (lib.mapAttrsToList f attrs);
          quote = builtins.toJSON;
          imageCode = ref: if ref == "Local image archive" then ref else "`${ref}`";

          # Exact vhost matches include routes declared outside services.my.
          proxyFor =
            domain:
            if domain == null then
              "unaddressed"
            else
              let
                nginx = hosts.glass.config.services.nginx.virtualHosts ? ${domain};
                caddy = hosts.shard.config.services.caddy.virtualHosts ? ${domain};
              in
              if nginx && caddy then
                "both"
              else if nginx then
                "nginxOnly"
              else if caddy then
                "caddyOnly"
              else
                "unmatched";

          mkZone = title: color: sources: { inherit title color sources; };
          zones = {
            nginxOnly = mkZone "Nginx · glass" "green" [ "glass.nginx" ];
            caddyOnly = mkZone "Caddy · shard" "sky" [ "shard.caddy" ];
            both = mkZone "Nginx + Caddy" "indigo" [
              "glass.nginx"
              "shard.caddy"
            ];
            unaddressed = mkZone "No domain" "slate" [ ];
            unmatched = mkZone "No matching proxy" "slate" [ ];
          };

          inventory = lib.mapAttrs (
            host: machine:
            let
              inherit (machine.config.virtualisation.quadlet) containers;
              # These Quadlets are declared outside the stack module.
              standalone.glass.scrutiny = [ "scrutiny" ];
              standalone.shard.tranquil-pds = [ "tranquil-pds-db" ];
              # This hand-written Caddy route has no services.my domain.
              extraDomains.glass.karaoke = "einfachnextlevel.karaoke.keyruu.de";
              image =
                unit:
                let
                  ref = containers.${unit}.containerConfig.image;
                in
                if lib.hasPrefix "docker-archive:" ref then "Local image archive" else ref;
              # Den labels definitions by aspect. The original attribute position still points to the file.
              sourceFor =
                name:
                let
                  paths = map (
                    def:
                    let
                      pos = builtins.unsafeGetAttrPos name def.value;
                    in
                    lib.removePrefix "${toString ../.}/" (pos.file or "")
                  ) machine.options.services.my.definitionsWithLocations;
                  public =
                    path:
                    lib.any (prefix: lib.hasPrefix prefix path) [
                      "modules/aspects/services/"
                      "modules/aspects/server/"
                      "modules/hosts/${host}/"
                    ];
                in
                lib.findFirst public null paths;
              # Stack dependencies use .container; explicit systemd dependencies use .service.
              requirements =
                unit:
                let
                  refs = containers.${unit}.unitConfig.Requires or [ ];
                  resolve =
                    ref:
                    let
                      matched = builtins.match "(.+)[.](container|service)" ref;
                    in
                    lib.optional (matched != null && containers ? ${builtins.head matched}) (builtins.head matched);
                in
                lib.unique (lib.concatMap resolve refs);
              service =
                name: svc:
                let
                  members = lib.attrNames (svc.stack.containers or { });
                  units =
                    if svc.stack.enable or false then
                      map (short: if lib.length members == 1 then short else "${name}-${short}") members
                    else
                      standalone.${host}.${name} or [ ];
                  requires = lib.genAttrs units requirements;
                  domain = if svc.domain != null then svc.domain else extraDomains.${host}.${name} or null;
                  zone = proxyFor domain;
                  images = lib.genAttrs (units ++ lib.concatLists (lib.attrValues requires)) image;
                  summary = if domain == null then "No domain" else domain;
                  label = if domain == null then summary else "${summary} · ${zones.${zone}.title}";
                  details =
                    if images == { } then
                      "No associated Quadlet containers"
                    else
                      lines (unit: ref: "- ${unit}: ${imageCode ref}") images;
                in
                {
                  inherit
                    zone
                    images
                    requires
                    domain
                    summary
                    label
                    ;
                  inherit (svc) title;
                  id = "svc_${name}";
                  icon = serviceIcon name;
                  source = svc.source or (sourceFor name);
                  description = "${label}\n\n${details}";
                };
              # Gatus is a native service with a bespoke Caddy route, outside services.my.
              extra = lib.optionalAttrs (host == "glass" && machine.config.services.gatus.enable) {
                gatus = {
                  title = "Gatus";
                  domain = "status.peeraten.net";
                  source = "modules/aspects/server/monitoring/gatus.nix";
                };
              };
            in
            lib.mapAttrs service (extra // machine.config.services.my)
          ) hosts;

          # A matching hostname alone doesn't establish that Caddy forwards to glass.
          routesToGlass =
            app:
            let
              vhost = hosts.shard.config.services.caddy.virtualHosts.${app.domain} or null;
            in
            app.domain != null
            && vhost != null
            && lib.hasInfix "reverse_proxy http://${hosts.glass.config.services.mesh.ip}:" vhost.extraConfig;
          forwarded = lib.filter routesToGlass (lib.attrValues inventory.glass);

          model =
            host: apps:
            let
              groups = lib.groupBy (app: app.zone) (lib.attrValues apps);
              card = app: ''
                ${app.id} = service ${quote app.title} {
                  style { color ${zones.${app.zone}.color} }
                  icon ${app.icon}
                  summary ${quote app.summary}
                  description """${app.description}"""
                  ${lib.optionalString (
                    zones.${app.zone}.sources != [ ]
                  ) ''link https://${app.domain} "Open service"''}
                  ${lib.optionalString (app.source != null) ''link ${sourceBase}/${app.source} "View source"''}
                  ${lines (unit: ref: ''
                    unit_${unit} = container ${quote unit} ${quote ref} {
                      description """${imageCode ref}"""
                    }
                  '') app.images}
                  ${lines (
                    unit: deps: lib.concatMapStringsSep "\n" (dep: "unit_${unit} -> unit_${dep} 'Requires'") deps
                  ) app.requires}
                }
              '';
              group =
                id: entries:
                let
                  inherit (zones.${id}) title color sources;
                in
                ''
                  ${id} = zone ${quote title} {
                    style { color ${color} }
                    ${lib.concatMapStringsSep "\n" card entries}
                  }
                  ${lib.concatMapStringsSep "\n" (source: "${source} -> ${id}") sources}
                '';
              # Put the two proxy areas on either side of the shared area.
              order = lib.filter (id: groups ? ${id}) [
                "nginxOnly"
                "caddyOnly"
                "both"
                "unaddressed"
                "unmatched"
              ];
              # Anchor a wide row in each host so the stacked view fits on screen.
              wideRow =
                machine: zone: entries:
                let
                  row = lib.take 4 (lib.filter (app: app.zone == zone) entries);
                in
                lib.optionalString (lib.length row == 4) ''
                  rank same { ${lib.concatMapStringsSep ", " (app: "${machine}.${zone}.${app.id}") row} }
                '';
              detail =
                _: app:
                lib.optionalString (app.images != { }) ''
                  view ${host}_${app.id} of ${host}.${app.zone}.${app.id} {
                    title ${quote "${host} / Containers / ${app.title}"}
                    description ${quote app.label}
                    include ${app.id}, ${app.id}.*
                  }
                '';
            in
            pkgs.writeText "${host}.c4" ''
              model {
                extend ${host} {
                  ${lines group groups}
                }
              }
              deployment {
                machine ${host} '${if host == "glass" then "Home · glass" else "Hetzner · shard"}' {
                  instanceOf ${host}.${if host == "glass" then "nginx" else "caddy"}
                  ${lines (_: app: "instanceOf ${host}.${app.zone}.${app.id}") apps}
                }
              }
              views {
                view ${host}Services of ${host} {
                  title '${host} · Services by proxy'
                  order 2
                  ${
                    if host == "glass" then
                      ''
                        group 'Hetzner · shard' {
                          color indigo
                          include shard.caddy
                        }
                        include glass with { title 'Home · glass' }
                        include glass.nginx
                      ''
                    else
                      ''
                        include shard with { title 'Hetzner · shard' }
                        include shard.caddy
                      ''
                  }
                  ${lib.concatMapStringsSep "\n" (id: "include ${id}, ${id}.*") order}
                  ${lib.optionalString (host == "shard" && forwarded != [ ]) ''
                    include glass with { title 'Home · glass' }
                    include ${lib.concatMapStringsSep ", " (app: "glass.${app.zone}.${app.id}") forwarded}
                    // Keep the host-to-host WireGuard link instead of pulling glass alongside Caddy.
                    exclude shard.caddy -> glass
                    ${wideRow "glass" "both" forwarded}
                    ${wideRow "shard" "caddyOnly" (lib.attrValues apps)}
                  ''}
                  autoLayout TopBottom 74 32
                }
                ${lines detail apps}
              }
            '';
        in
        pkgs.runCommand "shinyflakes-service-map" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
          mkdir -p model/icons
          ${lines (_: icon: "cp ${icon} model/icons/${icon.name}") icons.images}
          cp ${src}/*.c4 model/
          substituteInPlace model/*.c4 --replace-quiet 'link ./repo/' 'link ${sourceBase}/'
          ${lines (host: apps: "cp ${model host apps} model/${host}.c4") inventory}
          export HOME="$TMPDIR"
          ln -s ${renderer}/node_modules node_modules
          cp ${src}/deployments.mjs .
          node deployments.mjs
          likec4=node_modules/.bin/likec4
          "$likec4" validate --max-warnings 0 model
          "$likec4" build model --output-single-file --no-build-webcomponent \
            --use-hash-history --base ./ --title Shinyflakes -o "$out"
          cp ${icons.license} "$out/dashboard-icons-LICENSE"

          cp ${src}/fleet.mjs .
          export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ pkgs.liberation_ttf ]; }}
          node fleet.mjs ${lib.getExe pkgs.chromium} "$out"
        '';
    };
}
