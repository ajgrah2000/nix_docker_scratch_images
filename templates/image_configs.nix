pkgs: {
  # Remove this option to use only the images defined here.
  extendDefaults = true;
  image_specs.docker-nix-hello.contents = [ pkgs.hello ];
}
