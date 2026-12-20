# Nix Docker scratch images

Build layered Docker images from Nix package lists, without a base distribution.
Each image starts a shell or command as `nixuser` (UID/GID 1000) with a writable
Nix profile. Use `nix profile list` to inspect installed packages and
`nix profile add nixpkgs#hello` to try another tool inside the container.

## Quick start

Use [Nix](https://nix.dev/install-nix.html) with `nix-command` and `flakes`
enabled on `x86_64-linux` or `aarch64-linux`. Running an image also requires
[Docker](https://docs.docker.com/engine/install/) and access to its daemon.
On Windows, run these commands inside WSL2 with Docker integration enabled.

From this checkout:

```sh
nix flake show
nix run .#docker-nix-minimal
nix run .#docker-nix-editor -- -v "$PWD:/data" -w /data
```

Or run directly from GitHub, using docker volume (-v) arguments :

| local path | container path  |  container permission |
| ----       | ----            |  ---- |
| ./         | /data           |  read-only  |
| ./projects | /data/projects/ |  writable |

```sh
nix run github:ajgrah2000/nix_docker_scratch_images#docker-nix-all -- -v "$PWD:/data:ro" -v "$PWD/projects:/data/projects"
```

The launcher loads the image and runs `docker run --rm -i`, adding `-t` for
interactive terminals. Changes outside mounted directories disappear on exit.
Put Docker options after the first `--` and a container command after the second:

```sh
nix run .#docker-nix-minimal -- -- nix profile list
nix run .#docker-nix-editor -- -v "$PWD:/data:ro" -- ls -la /data
```

To build the compressed image archive without starting Docker:

```sh
nix build .#docker-nix-minimal
docker load < result
docker run --rm docker-nix-minimal:latest id
```

## Included images

| Image | Additional tools |
| --- | --- |
| `docker-nix-minimal` | Bash, core utilities, Nix and certificates |
| `docker-nix-editor` | Development utilities, Nano and Vim |
| `docker-nix-opencode` | Development utilities, OpenCode and Codex |
| `docker-nix-all` | Editors, C/C++, Rust, diagram tools, OpenCode, Codex, Mesa and Vulkan loader |
| `docker-nix-claude` | Editors, C/C++, Rust, diagram tools and Claude Code |
| `docker-nix-graphics` | Blender, editors, OpenCode and Codex |
| `docker-nix-nocargo` | C/C++, editors, diagram tools, OpenCode and Codex |
| `docker-nix-esp` | Rust, ESP tooling, editors, OpenCode, Codex and `nix-ld` |

See [image_configs.nix](image_configs.nix) for the complete package lists.

## Create a project from the template

```sh
mkdir my-images
cd my-images
git init
nix flake init -t github:ajgrah2000/nix_docker_scratch_images
git add flake.nix image_configs.nix
bash nix_docker_from_scratch.sh
bash nix_docker_from_scratch.sh docker-nix-hello -- hello
```

The helper lists images for the host system. Use `--system aarch64-linux`
before the image name to select another target. The helper mounts `./data` at
`/data` and, when present, mounts `./data/opencode.json` at `/opencode.json`
and `~/.local/share/opencode/auth.json` at the same path under the container
user's home. Use `nix run` directly to choose your own mounts.

### Customize images

Edit the generated `image_configs.nix`. This example adds an image to the
defaults from the project's locked input:

```nix
pkgs: {
  extendDefaults = true;
  image_specs.docker-nix-hello = {
    contents = [ pkgs.hello ];
    config.Env = [ "GREETING=hello" ];
  };
}
```

Local definitions replace images of the same name. Omit `extendDefaults` to
use only local images, or remove the file to use only the defaults. Compare the
[replacement](examples/image_configs.nix.simple) and
[extension](examples/image_configs.nix.extend) examples.

Use `config` for Docker image settings, `nixpkgsConfig.allowUnfree = true;`
for packages that need it, and `nixLdCompat = true;` for downloaded Linux
binaries that expect the standard glibc loader.

### ESP32-S3 Rust/ESP-IDF

The ESP image provides Rustup, build prerequisites, `/usr/bin/env`, a writable
`/tmp`, and the `NIX_LD` and `NIX_LD_LIBRARY_PATH` settings for Xtensa tools.
From a Rusted C64 checkout, mount the project with:

```sh
nix run /path/to/nix_docker_scratch_images#docker-nix-esp -- -v "$PWD:/data"
```

Inside the container, run `/data/esp32s3/setup-esp-emu.sh`, source
`~/export-esp.sh`, then run `cargo +esp esp32s3 --locked` from `/data`.

## Development

[flake.nix](flake.nix) exposes image archives as packages and Docker launchers
as apps. [docker_nix/flake.nix](docker_nix/flake.nix) builds the layers,
initial profile and entrypoint.

```sh
nix flake check --all-systems --no-build
nix run .#docker-nix-minimal -- -- id
```

In Git repositories, Nix only sees tracked files. Stage new configuration files
before evaluating the flake. To update the template project's pinned source,
run `nix flake update remote-src`.

Based on [grigio/docker-nixuser](https://github.com/grigio/docker-nixuser).
