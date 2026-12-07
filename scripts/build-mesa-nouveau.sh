#!/usr/bin/env bash
set -euo pipefail

# Build and install patched Mesa 26.2.4 into an isolated /opt/mesa-nouveau prefix
# so system Mesa and Xorg are left completely untouched.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
MESA_VERSION="${MESA_VERSION:-26.2.4}"
MESA_SRC="${MESA_SRC:-/tmp/mesa-${MESA_VERSION}}"
PREFIX="${PREFIX:-/opt/mesa-nouveau}"
JOBS="${JOBS:-$(nproc)}"

if [[ ! -d "$MESA_SRC" ]]; then
  TARBALL="/tmp/mesa-${MESA_VERSION}.tar.xz"
  if [[ ! -f "$TARBALL" ]]; then
    echo "Downloading Mesa ${MESA_VERSION}..."
    curl -fL -o "$TARBALL" "https://archive.mesa3d.org/mesa-${MESA_VERSION}.tar.xz"
  fi
  mkdir -p "$MESA_SRC"
  tar -xf "$TARBALL" -C "$MESA_SRC" --strip-components=1
fi

pushd "$MESA_SRC" >/dev/null

if [[ -d .git ]]; then
  for p in "$REPO_ROOT"/patches/000*.patch; do
    git am "$p"
  done
else
  patch -p1 --forward < "$REPO_ROOT/patches/mesa-26.2.4-nouveau-vp3-all.patch"
fi

meson setup build \
  -Dplatforms=x11 \
  -Dgallium-drivers=nouveau,softpipe \
  -Dvulkan-drivers= \
  -Dgallium-va=enabled \
  -Dvideo-codecs=all \
  -Dllvm=disabled \
  -Dglx=dri \
  -Degl=enabled \
  -Dgbm=enabled \
  -Dglvnd=enabled \
  -Dvalgrind=disabled \
  -Dlibunwind=disabled \
  -Dlmsensors=disabled \
  -Dzstd=enabled \
  -Dbuild-tests=false \
  -Dprefix="$PREFIX" \
  -Dbuildtype=release

ninja -C build -j"$JOBS"
sudo ninja -C build install

popd >/dev/null
echo "Installed patched Mesa ${MESA_VERSION} to ${PREFIX}"
