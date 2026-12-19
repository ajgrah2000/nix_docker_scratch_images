{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      buildImages =
        { system, image_configs }:

        let
          # Shared nixpkgs set for images that don't need a custom nixpkgs config.
          basePkgs = nixpkgs.legacyPackages.${system};

          # Base image configs evaluated with the shared pkgs.
          baseSpecs = image_configs basePkgs;

          runScript =
            name: imageDrv:
            basePkgs.writeShellScriptBin "run-${name}" ''
              set -euo pipefail
              options=(--rm -i)
              if [[ -t 0 && -t 1 ]]; then
                options+=(-t)
              fi
              # A second -- separates Docker options from the container command.
              while (( $# )); do
                if [[ $1 == -- ]]; then
                  shift
                  break
                fi
                options+=("$1")
                shift
              done
              docker load < ${imageDrv} >&2
              exec docker run "''${options[@]}" ${basePkgs.lib.escapeShellArg name} "$@"
            '';

          buildLayeredImage =
            name: image_specs:
            let
              # If this spec carries a nixpkgs config (e.g. allowUnfree), re-evaluate
              # the image configs with a nixpkgs instance that has it. Packages are
              # validated (unfree, etc.) when their derivation is created, so the
              # spec's contents must come from that configured instance.
              legacyConfig = image_specs.config or { };
              nixpkgsConfig =
                image_specs.nixpkgsConfig or (builtins.intersectAttrs { allowUnfree = true; } legacyConfig);
              pkgs =
                if nixpkgsConfig != { } then
                  import nixpkgs {
                    inherit system;
                    config = nixpkgsConfig;
                  }
                else
                  basePkgs;

              image_specs' =
                if nixpkgsConfig != { } then (image_configs pkgs).image_specs.${name} else image_specs;

              extraContents = image_specs'.contents;
              entrypoint = "/bin/entrypoint";
              imageConfig = builtins.removeAttrs (image_specs'.config or { }) [ "allowUnfree" ];
              extraEnv = imageConfig.Env or [ ];
              extraConfig = builtins.removeAttrs imageConfig [ "Env" ];
              nixLdCompat = image_specs'.nixLdCompat or false;

              nixLdLoaderPath =
                if system == "x86_64-linux" then
                  "lib64/ld-linux-x86-64.so.2"
                else if system == "aarch64-linux" then
                  "lib/ld-linux-aarch64.so.1"
                else
                  throw "nix-ld compatibility is only configured for x86_64-linux and aarch64-linux";

              nixLdLibraries = with pkgs; [
                stdenv.cc.cc
                zlib
                openssl
                curl
                xz
                zstd
                libusb1
                libffi
                ncurses
                expat
                libxml2
              ];

              nixLdCompatPackages = if nixLdCompat then [ pkgs.nix-ld ] ++ nixLdLibraries else [ ];

              nixLdExtraCommands =
                if nixLdCompat then
                  ''
                    mkdir -p "$(dirname ${nixLdLoaderPath})" usr/bin tmp
                    ln -s ${pkgs.nix-ld}/libexec/nix-ld "${nixLdLoaderPath}"
                    ln -s ${pkgs.coreutils}/bin/env usr/bin/env
                    chmod 1777 tmp
                  ''
                else
                  "";

              nixLdEnv =
                if nixLdCompat then
                  [
                    "NIX_LD=${pkgs.stdenv.cc.bintools.dynamicLinker}"
                    "NIX_LD_LIBRARY_PATH=${pkgs.lib.makeLibraryPath nixLdLibraries}"
                  ]
                else
                  [ ];

              # This package list is intended to be packages that 'must exist'
              # for the docker build to occur (essentially all commands in here).
              minimal_packages = with pkgs; [
                bashInteractive
                coreutils
                nix
                cacert
                shadow
                util-linux
              ];

              uniquePackages = pkgs.lib.unique (minimal_packages ++ extraContents ++ nixLdCompatPackages);

              # Try to ensure priorities are unique by applying a scale factor and index set during build.
              preBakedProfileManifest =
                let
                  scale = builtins.length uniquePackages + 1;
                  elements = pkgs.lib.imap0 (
                    i: pkg:
                    let
                      outputsToInstall = pkg.meta.outputsToInstall or (if pkg ? outputs then pkg.outputs else [ "out" ]);
                      allStorePaths =
                        if pkg ? outputs then map (outName: "${pkg.${outName}}") outputsToInstall else [ "${pkg}" ];

                    in
                    {
                      name = pkg.pname or pkg.name;
                      value = {
                        active = true;
                        priority = (pkg.meta.priority or 5) * scale + i;
                        outputs = outputsToInstall;
                        # These are installed store paths, not upgradable flake references.
                        storePaths = allStorePaths;
                      };
                    }
                  ) uniquePackages;
                in
                pkgs.writeTextDir "root/.local/state/nix/profiles/profile/manifest.json" (
                  builtins.toJSON {
                    version = 3;
                    elements = builtins.listToAttrs elements;
                  }
                );

            in
            pkgs.dockerTools.buildLayeredImage {
              inherit name;
              tag = "latest";
              includeNixDB = true;

              uid = 1000;
              gid = 1000;

              # minimal set of packages needed for the scripts within this flake to work.
              contents = uniquePackages ++ [
                preBakedProfileManifest
                (pkgs.writeTextDir "etc/nix/nix.conf" ''
                  experimental-features = nix-command flakes
                  substituters = https://cache.nixos.org/
                  trusted-users = root nixuser
                  sandbox = false
                  build-users-group =
                  ssl-cert-file = ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
                '')

                (pkgs.writeTextDir "etc/passwd" ''
                  root:x:0:0::/root:/bin/bash
                  nixuser:x:1000:1000::/home/nixuser:/bin/bash
                '')

                (pkgs.writeTextDir "etc/group" ''
                  root:x:0:
                  nixuser:x:1000:
                  nixbld:x:30000:1000
                '')

                (pkgs.writeScriptBin "entrypoint" ''
                  #!/bin/bash
                  set -euo pipefail
                  mkdir -p /nix/store/.links
                  mkdir -p /nix/var/nix/{db,profiles,gcroots,temproots,userpool}
                  mkdir -p /nix/var/nix/profiles/per-user/1000
                  # Don't recurse, as docker duplicates files on chmod (even when identical).
                  chown 1000:1000 /nix/store/ /nix/store/.links
                  chmod 755 /nix/store/
                  chown -R 1000:1000 /nix/var/

                  # Docker may have created parent directories for bind mounts.
                  # Only adjust the directories themselves, never mounted credentials.
                  home=/home/nixuser
                  profiles="$home/.local/state/nix/profiles"
                  install -d -o 1000 -g 1000 "$home" "$home/.cache" "$home/.local" \
                    "$home/.local/share" "$home/.local/share/opencode" \
                    "$home/.local/state" "$home/.local/state/nix" "$profiles"
                  if [[ ! -e "$profiles/profile" && ! -L "$profiles/profile" ]]; then
                    ln -s /root/.local/state/nix/profiles/profile "$profiles/profile"
                  fi
                  if [[ ! -e "$home/.nix-profile" && ! -L "$home/.nix-profile" ]]; then
                    ln -s "$profiles/profile" "$home/.nix-profile"
                  fi
                  if (( $# == 0 )); then set -- bash; fi
                  exec setpriv --reuid=1000 --regid=1000 --init-groups \
                    env HOME="$home" USER=nixuser NIX_REMOTE= "$@"
                '')
              ];

              extraCommands = nixLdExtraCommands;

              config = {
                WorkingDir = "/home/nixuser";
                Entrypoint = [ entrypoint ];
                Env = [
                  "HOME=/tmp"
                  "USER=nixuser"
                  "PATH=/bin:/usr/bin:/home/nixuser/.nix-profile/bin"
                  "TMPDIR=/home/nixuser/.cache"
                  "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
                  "NIX_SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
                  "NIX_REMOTE_TRUSTED_PUBLIC_KEYS=cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
                  "NIX_REMOTE="
                  "UMASK=022"
                  "NIX_PATH=nixpkgs=flake:nixpkgs"
                ]
                ++ extraEnv
                ++ nixLdEnv;
              }
              // extraConfig;
            };

          images = basePkgs.lib.mapAttrs buildLayeredImage baseSpecs.image_specs;
          runScripts = basePkgs.lib.mapAttrs runScript images;

        in
        {
          packages = images;
          inherit runScripts;
        };
    in
    {
      lib.buildImages = buildImages;
    };
}
