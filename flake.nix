{
  description = "Layered Docker images with a writable Nix profile";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    builder.url = "path:./docker_nix/";
  };

  outputs =
    { nixpkgs, builder, ... }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      defaults = import ./image_configs.nix;

      buildOutputs =
        {
          system,
          imageConfigs ? defaults,
        }:
        let
          built = builder.lib.buildImages {
            inherit system;
            image_configs = imageConfigs;
          };
        in
        {
          inherit (built) packages;
          apps = lib.mapAttrs (name: script: {
            type = "app";
            program = "${script}/bin/run-${name}";
            meta.description = "Load and run ${name} with Docker";
          }) built.runScripts;
        };

      mkOutputs =
        {
          imageConfigsPath ? null,
        }:
        let
          imageConfigs =
            if imageConfigsPath == null || !builtins.pathExists imageConfigsPath then
              defaults
            else
              pkgs:
              let
                local = import imageConfigsPath pkgs;
              in
              if local.extendDefaults or false then
                local
                // {
                  image_specs = (defaults pkgs).image_specs // local.image_specs;
                }
              else
                local;
          outputs = lib.genAttrs systems (system: buildOutputs { inherit system imageConfigs; });
        in
        {
          packages = lib.mapAttrs (_: output: output.packages) outputs;
          apps = lib.mapAttrs (_: output: output.apps) outputs;
        };

      template = {
        path = ./templates;
        description = "Customizable Docker images with Nix";
        welcomeText = ''
          In a Git repository, stage `flake.nix` and `image_configs.nix` first.

          - List images: `bash nix_docker_from_scratch.sh`
          - Run an image: `bash nix_docker_from_scratch.sh docker-nix-hello`
        '';
      };
    in
    mkOutputs { }
    // {
      lib = { inherit buildOutputs mkOutputs; };
      templates = {
        docker-scratch = template;
        default = template;
      };
    };
}
