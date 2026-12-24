#!/usr/bin/env bash
# Update pkgs/microkit-sdk.nix and README.md to the latest stable seL4/microkit release.
# Each SDK archive must carry a good signature from a key in microkit-release-keys.asc.
# Idempotent: prints "up to date" when nothing changes.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
file=microkit-sdk.nix
readme=../README.md
keys=microkit-release-keys.asc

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

# Verify against a keyring that holds the pinned release keys and nothing else.
export GNUPGHOME=$tmpdir/gnupg
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --import "$keys"

verify() {
  local file=$1 sig=$2 url=$3 status
  # GOODSIG is absent for expired and revoked keys, which gpg itself may accept.
  if ! status=$(gpg --batch --status-fd 1 --verify "$sig" "$file" 2> "$tmpdir/gpg.log") ||
    ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$status"; then
    cat "$tmpdir/gpg.log" >&2
    echo "no good signature from a key in pkgs/$keys for $url" >&2
    echo "if the release has a new signer, confirm the key with upstream before adding it" >&2
    return 1
  fi
}

sri() {
  local url=$1 tmp hash
  tmp=$(mktemp "$tmpdir/sdk.XXXXXX")
  curl -fsSL -o "$tmp" "$url"
  curl -fsSL -o "$tmp.asc" "$url.asc"
  verify "$tmp" "$tmp.asc" "$url" || exit 1
  hash=$(nix hash file --sri "$tmp")
  rm -f "$tmp" "$tmp.asc"
  if [[ ! "$hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
    echo "unexpected SRI hash '$hash' for $url" >&2
    exit 1
  fi
  printf '%s\n' "$hash"
}

base=https://github.com/seL4/microkit/releases/download/$latest
linux_x86=$(sri "$base/microkit-sdk-$latest-linux-x86-64.tar.gz")
linux_arm=$(sri "$base/microkit-sdk-$latest-linux-aarch64.tar.gz")
macos_arm=$(sri "$base/microkit-sdk-$latest-macos-aarch64.tar.gz")
macos_x86=$(sri "$base/microkit-sdk-$latest-macos-x86-64.tar.gz")

# Each hash belongs to the closest `"<system>" = {` line above it.
awk -v ver="$latest" \
  -v linux_x86="$linux_x86" -v linux_arm="$linux_arm" \
  -v macos_arm="$macos_arm" -v macos_x86="$macos_x86" '
  BEGIN {
    hash["x86_64-linux"] = linux_x86
    hash["aarch64-linux"] = linux_arm
    hash["aarch64-darwin"] = macos_arm
    hash["x86_64-darwin"] = macos_x86
  }
  /^    "[a-z0-9_-]+" = \{$/ { split($0, parts, "\""); platform = parts[2] }
  /^  version = "/ { v_count++; print "  version = \"" ver "\";"; next }
  /^      hash = "/ && platform in hash { h_count++; print "      hash = \"" hash[platform] "\";"; delete hash[platform]; next }
  { print }
  END {
    if (v_count != 1 || h_count != 4) {
      printf "expected 1 version line and 4 hash lines in microkit-sdk.nix (got %d and %d)\n", v_count, h_count > "/dev/stderr"
      exit 1
    }
  }
' "$file" > "$tmpdir/$file"

cp "$tmpdir/$file" "$file"
cp "$tmpdir/README.md" "$readme"

echo "updated microkit-sdk: $current -> $latest"
