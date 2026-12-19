#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 [--system SYSTEM] [IMAGE [DOCKER_OPTIONS... [-- COMMAND...]]]"
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --system)
    if (( $# < 2 )); then usage >&2; exit 2; fi
    system=$2
    shift 2
    ;;
  *) system=$(nix eval --impure --raw --expr builtins.currentSystem) ;;
esac

case "$system" in
  x86_64-linux|aarch64-linux) ;;
  *) echo "Unsupported system: $system" >&2; exit 2 ;;
esac

apps=".#apps.$system"
images=$(nix eval --raw "$apps" --apply 'apps: builtins.concatStringsSep "\n" (builtins.attrNames apps)')
if (( $# == 0 )); then
  usage
  printf 'Images for %s:\n%s\n' "$system" "$images"
  exit 0
fi

image=$1
shift
if ! grep -Fxq -- "$image" <<< "$images"; then
  printf 'Unknown image: %s\nAvailable images:\n%s\n' "$image" "$images" >&2
  exit 2
fi

mkdir -p "$PWD/data"
mounts=(-v "$PWD/data:/data")
auth="$HOME/.local/share/opencode/auth.json"
if [[ -f "$auth" ]]; then
  mounts+=(-v "$auth:/home/nixuser/.local/share/opencode/auth.json")
fi
if [[ -f "$PWD/data/opencode.json" ]]; then
  mounts+=(-v "$PWD/data/opencode.json:/opencode.json")
fi

exec nix run "$apps.$image" -- "${mounts[@]}" "$@"
