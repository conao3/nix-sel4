#!/usr/bin/env bash
# Update pkgs/microkit-sdk.nix to the latest stable seL4/microkit release.
# Idempotent: prints "up to date" when nothing changes.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
file=microkit-sdk.nix

auth=()
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

latest=$(curl -fsSL "${auth[@]}" https://api.github.com/repos/seL4/microkit/releases/latest | jq -r .tag_name)
latest=${latest#v}
if [[ -z "$latest" || "$latest" == null ]]; then
  echo "failed to determine latest release" >&2
  exit 1
fi

current=$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$file")
if [[ "$current" == "$latest" ]]; then
  echo "up to date ($current)"
  exit 0
fi

sri() {
  local url=$1 tmp
  tmp=$(mktemp)
  curl -fsSL -o "$tmp" "$url"
  nix hash file --sri "$tmp"
  rm -f "$tmp"
}

base=https://github.com/seL4/microkit/releases/download/$latest
x86=$(sri "$base/microkit-sdk-$latest-linux-x86-64.tar.gz")
arm=$(sri "$base/microkit-sdk-$latest-linux-aarch64.tar.gz")

# hash lines appear in order: x86_64-linux, then aarch64-linux
awk -v ver="$latest" -v x86="$x86" -v arm="$arm" '
  /^  version = "/ { print "  version = \"" ver "\";"; next }
  /^      hash = "/ { n++; print "      hash = \"" (n == 1 ? x86 : arm) "\";"; next }
  { print }
' "$file" > "$file.tmp"
mv "$file.tmp" "$file"

echo "updated microkit-sdk: $current -> $latest"
