#!/bin/bash
# Runs in Dockerfile.plugins.rhel10. Installs the apip-plugins bundle into
# Kong's own rock tree and copies only the files the install added (plus the
# regenerated rock manifest) into OUT_DIR, for both APIP images to copy.
# Ownership is not carried over: each image applies its own.
#
#   apip-plugins-install VERSION|ROCKSPEC OUT_DIR
#
# ADR-0011 install guards: fails if the install does not finish, or if it adds
# a second version of, or replaces, a rock Kong already ships.

set -euo pipefail
export LC_ALL=C

bundle="$1"
out="$2"
trees=(/usr/local/share/lua /usr/local/lib/lua /usr/local/lib/luarocks)
manifest=/usr/local/lib/luarocks/rocks-5.1/manifest

rocks() { luarocks list --porcelain --tree system | cut -f1,2 | sort; }
files() { find "${trees[@]}" ! -type d | sort; }

rocks >/tmp/rocks-before
files >/tmp/files-before

if [[ "$bundle" == *.rockspec ]]; then
  (cd "$(dirname "$bundle")" && luarocks make --tree system "$(basename "$bundle")")
else
  luarocks install --tree system apip-plugins "$bundle"
fi

rocks >/tmp/rocks-after
files >/tmp/files-after

cut -f1 /tmp/rocks-before | sort -u >/tmp/kong-rock-names
join -t $'\t' /tmp/kong-rock-names /tmp/rocks-after >/tmp/kong-rocks-after
if [[ "$(cat /tmp/rocks-before)" != "$(cat /tmp/kong-rocks-after)" ]]; then
  echo "GUARD: the bundle changed rocks Kong already ships (before, then after):" >&2
  comm -3 /tmp/rocks-before /tmp/kong-rocks-after >&2
  exit 1
fi

mkdir -p "$out"
{ comm -13 /tmp/files-before /tmp/files-after; echo "$manifest"; } \
  | xargs -d '\n' cp --parents -t "$out"

echo "rocks added by apip-plugins $bundle:"
comm -13 /tmp/rocks-before /tmp/rocks-after
