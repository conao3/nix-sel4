#!/usr/bin/env bash
# Update pkgs/microkit-sdk.nix and README.md to the latest stable seL4/microkit release.
# Idempotent: prints "up to date" when nothing changes.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
file=microkit-sdk.nix
readme=../README.md

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

semver_re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$'

auth=()
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

latest=$(curl -fsSL "${auth[@]}" https://api.github.com/repos/seL4/microkit/releases/latest | jq -r .tag_name)
latest=${latest#v}
if [[ ! "$latest" =~ $semver_re ]]; then
  echo "failed to determine a valid semver release (got '${latest:-empty}')" >&2
  exit 1
fi

current=$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$file")
if [[ ! "$current" =~ $semver_re ]]; then
  echo "failed to read current version from $file" >&2
  exit 1
fi

render_readme() {
  local ver=$1 out=$2 badge_ver
  badge_ver=${ver//-/--}
  awk -v ver="$ver" -v badge_ver="$badge_ver" '
    {
      if (sub(/Microkit_SDK-[0-9]+\.[0-9]+\.[0-9]+(--[0-9A-Za-z.]+)?-blue/, "Microkit_SDK-" badge_ver "-blue")) badge_url++
      if (sub(/alt="Microkit SDK [0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?"/, "alt=\"Microkit SDK " ver "\"")) badge_alt++
      if (sub(/\(currently [0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?\)/, "(currently " ver ")")) table_ver++
      print
    }
    END {
      if (badge_url != 1 || badge_alt != 1 || table_ver != 1) {
        printf "expected 1 badge URL, 1 badge alt, and 1 table version in README.md (got %d, %d, %d)\n", badge_url, badge_alt, table_ver > "/dev/stderr"
        exit 1
      }
    }
  ' "$readme" > "$out"
}

render_readme "$latest" "$tmpdir/README.md"

if [[ "$current" == "$latest" ]]; then
  if ! cmp -s "$readme" "$tmpdir/README.md"; then
    cp "$tmpdir/README.md" "$readme"
    echo "synced README.md to microkit-sdk $latest"
  else
    echo "up to date ($current)"
  fi
  exit 0
fi

sri() {
  local url=$1 tmp hash
  tmp=$(mktemp "$tmpdir/sdk.XXXXXX")
  curl -fsSL -o "$tmp" "$url"
  hash=$(nix hash file --sri "$tmp")
  rm -f "$tmp"
  if [[ ! "$hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
    echo "unexpected SRI hash '$hash' for $url" >&2
    exit 1
  fi
  printf '%s\n' "$hash"
}

base=https://github.com/seL4/microkit/releases/download/$latest
x86=$(sri "$base/microkit-sdk-$latest-linux-x86-64.tar.gz")
arm=$(sri "$base/microkit-sdk-$latest-linux-aarch64.tar.gz")

# hash lines appear in order: x86_64-linux, then aarch64-linux
awk -v ver="$latest" -v x86="$x86" -v arm="$arm" '
  /^  version = "/ { v_count++; print "  version = \"" ver "\";"; next }
  /^      hash = "/ { h_count++; print "      hash = \"" (h_count == 1 ? x86 : arm) "\";"; next }
  { print }
  END {
    if (v_count != 1 || h_count != 2) {
      printf "expected 1 version line and 2 hash lines in microkit-sdk.nix (got %d and %d)\n", v_count, h_count > "/dev/stderr"
      exit 1
    }
  }
' "$file" > "$tmpdir/$file"

cp "$tmpdir/$file" "$file"
cp "$tmpdir/README.md" "$readme"

echo "updated microkit-sdk: $current -> $latest"
