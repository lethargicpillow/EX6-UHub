#!/usr/bin/env bash
# Reassemble the prebuilt image without running it.
set -euo pipefail
cd -- "$(dirname -- "$0")"
image=EX6-0.7.3-x86_64.AppImage
checksum=$(awk -v file="$image" '$2 == file { print $1 }' SHA256SUMS)
[[ $checksum =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid checksum manifest" >&2; exit 1; }
verify() { printf '%s  %s\n' "$checksum" "$1" | sha256sum --status -c -; }
if [[ -f $image ]] && verify "$image"; then
    chmod +x "$image"
else
    tmp=$(mktemp ./.ex6-image-XXXXXX)
    trap 'rm -f -- "$tmp"' EXIT
    cat parts/EX6.AppImage.{00..05} > "$tmp"
    verify "$tmp" || { echo 'AppImage SHA-256 mismatch' >&2; exit 1; }
    chmod 755 "$tmp"
    mv -T -- "$tmp" "$image"
fi
printf 'SHA-256 OK  %s/%s\n' "$PWD" "$image"
