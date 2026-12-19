{
  inputs.remote-src.url = "github:ajgrah2000/nix_docker_scratch_images";

  outputs =
    { remote-src, ... }:
    remote-src.lib.mkOutputs { imageConfigsPath = ./image_configs.nix; };
}
