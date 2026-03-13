#!/usr/bin/env bash
# Build libvosk.so for Raspberry Pi (Linux aarch64) using Docker.
#
# On Apple Silicon, the arm64 container runs natively -- no QEMU overhead
# for CPU instructions, only filesystem abstraction.
#
# Output: dist/vosk-<version>-pi-aarch64/libvosk.so + buildinfo.md
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")" && pwd)"
IMAGE_NAME="vosk-pi-aarch64-build"
NJOBS="${NJOBS:-4}"
DOCKER_NO_CACHE="${DOCKER_NO_CACHE:-}"

# --- Preflight ---

echo "==> Preflight checks"

docker info > /dev/null 2>&1 || { echo "ERROR: Docker is not running."; exit 1; }

if ! git -C "$PROJECT_ROOT" submodule status kaldi | grep -qv '^-'; then
    echo "==> Initializing submodules"
    git -C "$PROJECT_ROOT" submodule update --init
fi

echo "    Docker: running"
echo "    Submodules: ready"

# --- Build Docker image ---

echo "==> Building Docker image (NJOBS=$NJOBS, this will take a while on first run)..."
DOCKER_BUILD_ARGS=(
    -f "$PROJECT_ROOT/docker/Dockerfile.pi-aarch64"
    --build-arg NJOBS="$NJOBS"
    -t "$IMAGE_NAME"
)
if [ -n "$DOCKER_NO_CACHE" ]; then
    DOCKER_BUILD_ARGS+=(--no-cache)
fi
docker build "${DOCKER_BUILD_ARGS[@]}" "$PROJECT_ROOT"

# --- Extract libvosk.so ---

echo "==> Extracting libvosk.so from container"

CONTAINER_ID=$(docker create "$IMAGE_NAME")
trap "docker rm $CONTAINER_ID > /dev/null" EXIT

docker cp "$CONTAINER_ID:/build/libvosk.so" "$PROJECT_ROOT/libvosk.so.tmp"

# --- Gather version info ---

VOSK_VERSION=$(grep -m1 'version=' "$PROJECT_ROOT/vosk-api/python/setup.py" | sed 's/.*"\(.*\)".*/\1/')
VOSK_COMMIT=$(git -C "$PROJECT_ROOT/vosk-api" rev-parse --short HEAD)
KALDI_COMMIT=$(git -C "$PROJECT_ROOT/kaldi" rev-parse --short HEAD)
BUILD_DATE="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
SHA256="$(shasum -a 256 "$PROJECT_ROOT/libvosk.so.tmp" | awk '{print $1}')"

# --- Create versioned dist folder ---

DIST_DIR="$PROJECT_ROOT/dist/vosk-${VOSK_VERSION}-pi-aarch64"
mkdir -p "$DIST_DIR"
mv "$PROJECT_ROOT/libvosk.so.tmp" "$DIST_DIR/libvosk.so"

cat > "$DIST_DIR/buildinfo.md" <<EOF
# libvosk.so Build Info

| Field       | Value                              |
|-------------|------------------------------------|
| vosk        | ${VOSK_VERSION} (${VOSK_COMMIT})   |
| kaldi       | ${KALDI_COMMIT}                    |
| arch        | aarch64                            |
| os          | Linux (Debian Bookworm)            |
| target      | Raspberry Pi (arm64)               |
| mathlib     | OpenBLAS (DYNAMIC_ARCH)            |
| build date  | ${BUILD_DATE}                      |
| sha256      | \`${SHA256}\` |
EOF

echo ""
echo "==> Build complete!"
echo "    Output:    $DIST_DIR/libvosk.so"
echo ""
echo "    vosk:      $VOSK_VERSION (commit $VOSK_COMMIT)"
echo "    kaldi:     commit $KALDI_COMMIT"
echo "    arch:      aarch64 (Linux)"
echo "    mathlib:   OpenBLAS"
echo "    sha256:    $SHA256"
echo "    built:     $BUILD_DATE"
echo ""
echo "Verification:"
file "$DIST_DIR/libvosk.so"
