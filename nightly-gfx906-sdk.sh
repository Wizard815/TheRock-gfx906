#!/bin/bash
# Make the gfx906 (MI50/MI60) ROCm SDK image from AMD's nightly gfx906 tarball
# instead of building ROCm here. Takes minutes, not most of a day.
#
#   ./nightly-gfx906-sdk.sh                 # newest nightly
#   ./nightly-gfx906-sdk.sh 20270101        # the nightly of that date
#   ./nightly-gfx906-sdk.sh list            # show what is available
#   TAG=my-image:tag ./nightly-gfx906-sdk.sh
#
# Needs docker, curl and ~25GB free (2.6GB download, ~10GB image). The image tag
# carries the nightly's date, so existing images are left alone.
#
# AMD does not publish checksums or signatures for these files, so the download
# is only protected by HTTPS. The script prints the sha256 for your records.
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
INDEX=https://nightly.repo.amd.com/rocm/core/tarball/
DEST=$SRC/build/nightly

names=$(curl -fsSL "$INDEX" \
    | grep -oE 'therock-dist-linux-gfx906-[0-9]+\.[0-9]+\.[0-9]+a[0-9]{8}\.tar\.gz' \
    | sort -u || true)
# Order by date, not by version text.
names=$(sed -E 's/.*a([0-9]{8})\.tar\.gz$/\1 &/' <<<"$names" | sort | cut -d' ' -f2)
[ -n "$names" ] || { echo "No gfx906 nightlies found at $INDEX" >&2; exit 1; }

want=${1:-latest}
case $want in
    list) tail -n 30 <<<"$names"; exit 0 ;;
    latest) name=$(tail -n 1 <<<"$names") ;;
    *) name=$(grep -F "a$want.tar.gz" <<<"$names" | tail -n 1 || true) ;;
esac
[ -n "$name" ] || { echo "No gfx906 nightly for '$want'. Try: $0 list" >&2; exit 1; }

ver=${name#therock-dist-linux-gfx906-}
ver=${ver%.tar.gz}
TAG=${TAG:-rocm10-gfx906:$ver-sdk}

# One directory per nightly: it is the docker build context.
mkdir -p "$DEST/$ver"
if [ ! -f "$DEST/$ver/$name" ]; then
    echo "Downloading $name"
    curl -fL --retry 3 -C - -o "$DEST/$ver/$name.part" "$INDEX$name"
    gzip -t "$DEST/$ver/$name.part"
    mv "$DEST/$ver/$name.part" "$DEST/$ver/$name"
fi
sha256sum "$DEST/$ver/$name"

docker build -f "$SRC/dockerfiles/gfx906-sdk.Dockerfile" \
    --build-arg ROCM_TARBALL="$name" \
    --build-arg ROCM_UNPACK_DIR=/opt/rocm/ \
    -t "$TAG" "$DEST/$ver"

echo "Source commits in $TAG:"
docker run --rm "$TAG" python3 -c '
import json
m = json.load(open("/opt/rocm/share/therock/therock_manifest.json"))
print("  TheRock", m["the_rock_commit"])
for s in m["submodules"]:
    if s["submodule_name"] in ("llvm-project", "rocm-libraries", "rocm-systems"):
        print(" ", s["submodule_name"], s["pin_sha"])
'
echo "Done: $TAG. The download stays in $DEST/$ver; delete it when you like."
