#!/bin/bash
set -euo pipefail

if (( $# > 1 )); then
    echo "Usage: $0 [--clean]" >&2
    exit 2
fi
case "${1:-}" in
    "") ;;
    --clean) ;;
    -h|--help)
        echo "Usage: $0 [--clean]"
        echo "Build incrementally by default; --clean discards compiled output."
        exit 0
        ;;
    *)
        echo "Usage: $0 [--clean]" >&2
        exit 2
        ;;
esac

echo "=== Starting Windows build using Docker ==="
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Use the same single GUI-owned CONFIG checkout as Linux/macOS. Initialize
# it before Docker mounts the workspace; do not initialize MAP's second copy.
if [[ ! -f "$PROJECT_ROOT/AOWIS-GUI/external/AOWIS-CONFIG/CMakeLists.txt" ]]; then
    (cd "$PROJECT_ROOT/AOWIS-GUI" && bash ./git_submodule_init.sh --config)
fi

SCRIPT_REL="tools/qt-windows/build_windows_inside_container.sh"
WINDOWS_IMAGE="aowis-qt-windows:6.12.0-mingw15"

# Resolve the immutable image ID: a rebuilt tag can contain a different ABI,
# compiler, or system library even when the version label stays the same.
if ! WINDOWS_IMAGE_ID=$(docker image inspect --format '{{.Id}}' "$WINDOWS_IMAGE" 2>/dev/null) || [ -z "$WINDOWS_IMAGE_ID" ]; then
    echo "Missing Windows toolchain image: $WINDOWS_IMAGE" >&2
    echo "Build it first: ./tools/qt-windows/docker_build.sh" >&2
    exit 1
fi

echo "Toolchain image: $WINDOWS_IMAGE ($WINDOWS_IMAGE_ID)"

# Docker rejects another build container for the same checkout, rather than
# letting two Ninja processes write into the same persistent build tree.
WINDOWS_CONTAINER_NAME="aowis-standalone-windows-$(printf '%s' "$(cd "$PROJECT_ROOT" && pwd -P)" | sha256sum | cut -c1-24)"

# Host networking: Docker's bridge DNS times out on this LAN (Go module
# downloads); the image build uses --network=host for the same reason.
docker run --rm --name "$WINDOWS_CONTAINER_NAME" \
    --network host \
    -e AOWIS_WINDOWS_BUILD_JOBS="${AOWIS_WINDOWS_BUILD_JOBS:-}" \
    -e AOWIS_WINDOWS_TOOLCHAIN_ID="$WINDOWS_IMAGE_ID" \
    -v "$PROJECT_ROOT":/project \
    -v aowis-windows-go-cache:/home/user/.cache/aowis-go \
    -w /project \
    "$WINDOWS_IMAGE_ID" \
    /bin/bash "/project/$SCRIPT_REL" "$@"

# Keep symbols for every distributed build, including those from previous
# clean builds. Do not include the private archive in the distribution ZIP.
EXE="$PROJECT_ROOT/build-windows/AOWIS-GUI/aowis-server-gui.exe"
BUILD_ID="$(sha256sum "$EXE" | cut -d ' ' -f 1)"
SYMBOL_DIR="$PROJECT_ROOT/build-windows-symbols/$BUILD_ID"
mkdir -p "$SYMBOL_DIR"
cp "$EXE" "$SYMBOL_DIR/aowis-server-gui.exe"
cp "$PROJECT_ROOT/build-windows/deploy/aowis-build-info.txt" "$SYMBOL_DIR/"
echo "Matching debug symbols: $SYMBOL_DIR"

echo "=== Creating cleaned up Windows distribution directory build-windows-dist ==="
DIST_NAME="aowis-controller-windows-x64"
DIST_ROOT="$PROJECT_ROOT/build-windows-dist"
DIST_DIR="$DIST_ROOT/$DIST_NAME"
ZIP_FILE="$DIST_ROOT/$DIST_NAME.zip"
rm -rf "$DIST_ROOT"
mkdir -p "$DIST_DIR"
cp -r "$PROJECT_ROOT"/build-windows/deploy/* "$DIST_DIR"/

echo "=== Creating ZIP archive ==="
(
    cd "$DIST_ROOT"
    zip -r "$ZIP_FILE" "$DIST_NAME"
)

echo "=== Windows build finished ==="
echo "Distribution folder: $DIST_DIR"
echo "ZIP archive: $ZIP_FILE"
