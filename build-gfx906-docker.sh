#!/bin/bash
# Build TheRock for gfx906 (MI50/MI60) inside an Ubuntu 24.04 container.
# For hosts with Docker but no toolchain (e.g. Unraid). Runs the GFX906.md
# recipe; sources, build tree, venv and ccache all stay in this checkout, so
# re-running resumes/rebuilds incrementally.
#
#   ./build-gfx906-docker.sh            # fetch sources (first run) + build
#   JOBS=8 ./build-gfx906-docker.sh     # more parallelism (needs more RAM)
#   ./build-gfx906-docker.sh shell      # interactive shell in the build env
#
# amd-llvm needs CMake >= 3.31 (Ubuntu 24.04 ships 3.28), so the builder
# installs upstream's pinned CMake (same version as build_manylinux_x86_64).
#
# Needs ~250GB free here and ~4-8GB RAM per job. Output: build/dist/rocm/ and
# build/archives/rocm-gfx906-<version>.tar.xz.
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
JOBS=${JOBS:-4}
IMAGE=${IMAGE:-therock-gfx906-builder}

docker build -t "$IMAGE" -f - "$SRC/dockerfiles" <<'EOF'
FROM ubuntu:24.04
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gfortran git ninja-build g++ pkg-config xxd automake libtool \
        python3-venv python3-dev libegl1-mesa-dev texinfo bison flex \
        curl make ca-certificates xz-utils jq patch \
    && rm -rf /var/lib/apt/lists/*
COPY install_pinned_patchelf.sh install_patchelf.sh install_ccache.sh install_cmake.sh \
     build_manylinux_x86_64.Dockerfile /tmp/inst/
RUN cd /tmp/inst \
    && env INSTALL_PREFIX=/usr/local ./install_pinned_patchelf.sh \
    && ./install_ccache.sh 4.12.1 \
    && ./install_cmake.sh 3.31.12 \
    && for t in cmake ctest cpack; do ln -sf /usr/local/therock-tools/bin/$t /usr/bin/$t; done \
    && rm -rf /tmp/inst
RUN git config --system --add safe.directory '*'
EOF

tty=()
[ -t 0 ] && tty=(-it)

if [ "${1:-}" = shell ]; then
    exec docker run --rm "${tty[@]}" -v "$SRC:/src" -w /src "$IMAGE" bash
fi

exec docker run --rm "${tty[@]}" \
    -v "$SRC:/src" -w /src \
    -e JOBS="$JOBS" -e CMAKE_BUILD_PARALLEL_LEVEL="$JOBS" \
    "$IMAGE" bash -euo pipefail -c '
if [ ! -d .venv ]; then
    python3 -m venv .venv
    .venv/bin/pip install --upgrade pip
fi
# Every run: requirements.txt changes with upstream merges, for example
# boto3 for the DVC step of fetch_sources.py, and an old venv would miss them.
# No single quotes in this block: it is one single-quoted bash -c string.
.venv/bin/pip install -q -r requirements.txt
source .venv/bin/activate

# First run only: submodules + patches. Re-running fetch_sources.py resets
# every submodule, so it is skipped once sources exist.
if [ ! -e .gfx906-sources-fetched ]; then
    python3 ./build_tools/fetch_sources.py
    touch .gfx906-sources-fetched
fi

# gfx906 compiler patches added after the first fetch: apply any not applied
# yet to an existing amd-llvm tree (fetch_sources.py applies them on a fresh one).
# git am strips leading "[...]" tags from the subject (e.g. "[AMDGPU][Scheduler]"),
# so match on the subject without them. amd-llvm is stamp-gated: changed sources
# alone do not rebuild it, so drop its build/stage stamps after applying, which
# rebuilds the compiler and every sub-project staged from it.
llvm_patched=0
for p in patches/amd-mainline/llvm-project/*.patch; do
    [ -e "$p" ] || continue
    subj="$(sed -n "s/^Subject: \[PATCH[^]]*\] *//p" "$p" | head -1 | sed -E "s/^(\[[^]]*\] *)+//")"
    if [ -z "$(git -C compiler/amd-llvm log --format=%h -n 200 -F --grep="${subj:0:50}")" ]; then
        echo "applying $(basename "$p") to compiler/amd-llvm"
        git -C compiler/amd-llvm -c user.name=therockbot -c user.email=therockbot@amd.com \
            am --whitespace=nowarn --no-gpg-sign "$PWD/$p"
        llvm_patched=1
    fi
done
if [ "$llvm_patched" = 1 ] && [ -d build/compiler/amd-llvm/stamp ]; then
    echo "amd-llvm patched: removing its build/stage stamps to force a rebuild"
    rm -f build/compiler/amd-llvm/stamp/build.stamp build/compiler/amd-llvm/stamp/stage.stamp
fi

eval "$(./build_tools/setup_ccache.py)"

if [ ! -f build/build.ninja ]; then
    cmake -B build -GNinja \
        -DTHEROCK_AMDGPU_FAMILIES=gfx906 \
        -DTHEROCK_TEST_AMDGPU_TARGETS=gfx906 \
        -DTHEROCK_ENABLE_ROCWMMA=OFF \
        -DTHEROCK_ENABLE_HIPBLASLTPROVIDER=OFF \
        -DTHEROCK_ENABLE_ROCJITSU=OFF \
        -DTHEROCK_ENABLE_EMULATION=OFF \
        -DCMAKE_C_COMPILER_LAUNCHER=ccache \
        -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
fi

ninja -C build -j"$JOBS"
ninja -C build artifacts
# TheRock no longer has an `archives` target (CI packs artifacts itself), so
# pack the unified install tree directly.
ver=$(python3 -c "import json; print(json.load(open(\"version.json\"))[\"rocm-version\"])")
mkdir -p build/archives
tar -C build/dist -cf - rocm | xz -T0 > "build/archives/rocm-gfx906-$ver.tar.xz"
echo "Done: build/dist/rocm/ and build/archives/rocm-gfx906-$ver.tar.xz"
'
