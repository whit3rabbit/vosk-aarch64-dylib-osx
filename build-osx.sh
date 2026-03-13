#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")" && pwd)"
NPROC="$(sysctl -n hw.ncpu)"

# --- Preflight checks ---

echo "==> Preflight checks"

if [ "$(uname -m)" != "arm64" ]; then
    echo "ERROR: This script targets Apple Silicon (arm64). Detected: $(uname -m)"
    exit 1
fi

if ! xcode-select -p &>/dev/null; then
    echo "ERROR: Xcode Command Line Tools not found. Install with: xcode-select --install"
    exit 1
fi

missing=()
for dep in automake autoconf libtool wget; do
    if ! command -v "$dep" &>/dev/null; then
        missing+=("$dep")
    fi
done
if [ ${#missing[@]} -gt 0 ]; then
    echo "ERROR: Missing brew dependencies: ${missing[*]}"
    echo "Install with: brew install ${missing[*]}"
    exit 1
fi

if [ ! -d "/System/Library/Frameworks/Accelerate.framework" ]; then
    echo "ERROR: Accelerate framework not found"
    exit 1
fi

echo "    arch: arm64"
echo "    cpus: $NPROC"
echo "    Accelerate: found"

# --- Submodule init ---

echo "==> Initializing submodules"
git -C "$PROJECT_ROOT" submodule update --init

# --- Build-time patches ---

# Files we will patch (restored on exit via trap)
DARWIN_MK="$PROJECT_ROOT/kaldi/src/makefiles/darwin.mk"
KALDI_TOOLS_MK="$PROJECT_ROOT/kaldi/tools/Makefile"
VOSK_MK="$PROJECT_ROOT/vosk-api/src/Makefile"

cleanup() {
    echo "==> Restoring patched files in submodules"
    git -C "$PROJECT_ROOT/kaldi" checkout -- src/makefiles/darwin.mk tools/Makefile 2>/dev/null || true
    git -C "$PROJECT_ROOT/vosk-api" checkout -- src/Makefile 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Applying build-time patches"

# 1. kaldi/src/makefiles/darwin.mk: remove -msse -msse2 from CXXFLAGS
sed -i '' 's/ -msse -msse2//' "$DARWIN_MK"

# 2. kaldi/tools/Makefile: remove -msse -msse2 from openfst_add_CXXFLAGS
sed -i '' 's/ -msse -msse2//' "$KALDI_TOOLS_MK"

# 3. vosk-api/src/Makefile: replace --shared -s with -dynamiclib (Apple ld does not support -s)
sed -i '' 's/--shared -s/-dynamiclib/' "$VOSK_MK"

echo "    patched: darwin.mk (removed SSE flags)"
echo "    patched: kaldi/tools/Makefile (removed SSE flags)"
echo "    patched: vosk-api/src/Makefile (--shared -s -> -dynamiclib)"

# --- Build kaldi/tools (openfst) ---

echo "==> Building kaldi/tools (openfst) with $NPROC jobs"
cd "$PROJECT_ROOT/kaldi/tools"
make -j"$NPROC" openfst

# --- Build kaldi/src ---

echo "==> Configuring kaldi/src"
cd "$PROJECT_ROOT/kaldi/src"
./configure --static --static-fst --use-cuda=no

echo "==> Building kaldi/src (online2 lm rnnlm) with $NPROC jobs"
make -j"$NPROC" online2 lm rnnlm

# --- Build vosk-api ---

echo "==> Building vosk-api"
cd "$PROJECT_ROOT/vosk-api/src"
make \
    KALDI_ROOT="$PROJECT_ROOT/kaldi" \
    OPENFST_ROOT="$PROJECT_ROOT/kaldi/tools/openfst" \
    EXT=dylib \
    HAVE_OPENBLAS_CLAPACK=0 \
    HAVE_ACCELERATE=1 \
    CXX=c++ \
    clean all

# --- Post-build ---

echo "==> Post-build"
cp "$PROJECT_ROOT/vosk-api/src/libvosk.dylib" "$PROJECT_ROOT/libvosk.dylib"
install_name_tool -id @rpath/libvosk.dylib "$PROJECT_ROOT/libvosk.dylib"

VOSK_VERSION=$(grep -m1 'version=' "$PROJECT_ROOT/vosk-api/python/setup.py" | sed 's/.*"\(.*\)".*/\1/')
VOSK_COMMIT=$(git -C "$PROJECT_ROOT/vosk-api" rev-parse --short HEAD)
KALDI_COMMIT=$(git -C "$PROJECT_ROOT/kaldi" rev-parse --short HEAD)
ARCH="$(uname -m)"
OS_VERSION="$(sw_vers -productVersion)"
BUILD_DATE="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
SHA256="$(shasum -a 256 "$PROJECT_ROOT/libvosk.dylib" | awk '{print $1}')"

# --- Create versioned dist folder ---

DIST_DIR="$PROJECT_ROOT/dist/vosk-${VOSK_VERSION}-osx-${ARCH}"
mkdir -p "$DIST_DIR"
cp "$PROJECT_ROOT/libvosk.dylib" "$DIST_DIR/libvosk.dylib"

cat > "$DIST_DIR/buildinfo.md" <<EOF
# libvosk.dylib Build Info

| Field       | Value                              |
|-------------|------------------------------------|
| vosk        | ${VOSK_VERSION} (${VOSK_COMMIT})   |
| kaldi       | ${KALDI_COMMIT}                    |
| arch        | ${ARCH}                            |
| os          | macOS ${OS_VERSION}                |
| mathlib     | Accelerate                         |
| build date  | ${BUILD_DATE}                      |
| sha256      | \`${SHA256}\` |
EOF

echo ""
echo "==> Build complete!"
echo "    Output:    $PROJECT_ROOT/libvosk.dylib"
echo "    Dist:      $DIST_DIR/"
echo ""
echo "    vosk:      $VOSK_VERSION (commit $VOSK_COMMIT)"
echo "    kaldi:     commit $KALDI_COMMIT"
echo "    arch:      $ARCH"
echo "    os:        macOS $OS_VERSION"
echo "    mathlib:   Accelerate"
echo "    sha256:    $SHA256"
echo "    built:     $BUILD_DATE"
echo ""
echo "Verification:"
file "$PROJECT_ROOT/libvosk.dylib"
otool -L "$PROJECT_ROOT/libvosk.dylib"
