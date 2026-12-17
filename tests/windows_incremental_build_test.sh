#!/usr/bin/env bash
set -euo pipefail

# Run the real Windows build scripts against a simulated Docker/Toolchain.
source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
fixture="$(mktemp -d)"
trap 'rm -rf -- "$fixture"' EXIT
project="$fixture/project"
mkdir -p "$project/tools/qt-windows" "$project/AOWIS-GUI/external/AOWIS-CONFIG" \
    "$project/AOWIS-GUI/external/AOWIS-NETWORK/tools" "$fixture/bin"
cp "$source_root/compile_windows.sh" "$project/"
cp "$source_root/tools/qt-windows/"{build_windows_inside_container.sh,aowis-support.c,aowis-support.cmd} \
    "$project/tools/qt-windows/"
touch "$project/AOWIS-GUI/external/AOWIS-CONFIG/CMakeLists.txt"
export WINEPREFIX="$fixture/wine"
drive="$WINEPREFIX/drive_c"
mkdir -p "$drive/aowis-deps/"{include,bin,lib} "$drive/aowis-python" "$drive/Qt/Tools/mingw/bin"
touch "$drive/aowis-deps/include/"{tiffio,png,turbojpeg,zstd,sqlite3}.h
touch "$drive/aowis-deps/bin/libtiff.dll" "$drive/aowis-python/python.exe" \
    "$drive/aowis-deps/lib/libsqlite3.dll.a" "$drive/Qt/Tools/mingw/bin/libgomp-1.dll"
echo native-sqlite > "$drive/aowis-deps/bin/sqlite3.dll"

export PATH="$fixture/bin:$PATH"
export MOCK_PROJECT="$project" MOCK_IMAGE_ID=sha256:windows-image-1
export MOCK_ENGINE=archive-one MOCK_EXE=exe-one

cat > "$fixture/bin/docker" <<'MOCK'
#!/bin/bash
set -euo pipefail
case "$1" in
    image)
        [[ "$2" == inspect && "$3" == --format && "$4" == '{{.Id}}' ]]
        echo "$MOCK_IMAGE_ID"
        ;;
    run)
        shift
        [[ "$1" == --rm && "$2" == --name && "$3" == aowis-standalone-windows-* ]]
        printf '%s\n' "$3" > "$MOCK_PROJECT/container-name"
        shift 3
        while [[ "$1" == -* ]]; do
            case "$1" in
                -e) export "$2"; shift 2 ;;
                -v|-w|--network) shift 2 ;;
                *) exit 2 ;;
            esac
        done
        [[ "$1" == "$MOCK_IMAGE_ID" && "$AOWIS_WINDOWS_TOOLCHAIN_ID" == "$MOCK_IMAGE_ID" ]]
        shift
        [[ "$1" == /bin/bash && "$2" == /project/tools/qt-windows/build_windows_inside_container.sh ]]
        shift 2
        exec bash "$MOCK_PROJECT/tools/qt-windows/build_windows_inside_container.sh" "$@"
        ;;
    *) exit 2 ;;
esac
MOCK
cat > "$project/AOWIS-GUI/external/AOWIS-NETWORK/tools/build_wireguard_engine.sh" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$GOOS" == windows && "$GOARCH" == amd64 && "$CC" == x86_64-w64-mingw32-gcc-posix ]]
mkdir -p "$1"
echo "$MOCK_ENGINE" > "$1/libaowis_wireguard.a"
echo header > "$1/libaowis_wireguard.h"
if [[ "${MOCK_FAIL_ENGINE:-0}" == 1 ]]; then exit 42; fi
MOCK
cat > "$fixture/bin/go" <<'MOCK'
#!/bin/bash
exit 0
MOCK
cat > "$fixture/bin/winepath" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$1" == -w && -s "$2" ]]
echo "Z:$2"
MOCK
cat > "$fixture/bin/qt-cmake" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$1" == . && "$2" == -G && "$3" == Ninja && "$4" == -B && "$5" == build-windows ]]
grep -Fxq -- '-DBUILD_TESTING=OFF' <(printf '%s\n' "$@")
mkdir -p build-windows/CMakeFiles build-windows/subproject
if [[ ! -f build-windows/CMakeCache.txt ]]; then echo configured > build-windows/CMakeCache.txt; fi
touch build-windows/build.ninja
MOCK
cat > "$fixture/bin/cmake" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$1" == --build && "$2" == build-windows && "$3" == --target && "$4" == aowis-server-gui && "$5" == --parallel ]]
if [[ ! -f build-windows/CMakeFiles/gui.o ]]; then echo compiled > build-windows/CMakeFiles/gui.o; fi
if [[ "${MOCK_FAIL_COMPILE:-0}" == 1 ]]; then echo 'simulated compile failure'; exit 42; fi
mkdir -p build-windows/AOWIS-GUI
echo "$MOCK_EXE" > build-windows/AOWIS-GUI/aowis-server-gui.exe
MOCK
cat > "$fixture/bin/x86_64-w64-mingw32-gcc-posix" <<'MOCK'
#!/bin/bash
set -euo pipefail
while [[ "$1" != -o ]]; do shift; done
touch "$2"
MOCK
cat > "$fixture/bin/x86_64-w64-mingw32-objdump" <<'MOCK'
#!/bin/bash
echo '1 .debug_info'
MOCK
cat > "$fixture/bin/x86_64-w64-mingw32-objcopy" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$1" == --strip-debug ]]
echo stripped > "$2"
MOCK
cat > "$fixture/bin/windeployqt" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$1" == --release && "$2" == --compiler-runtime && "$3" == --dir ]]
mkdir -p "$4/platforms"
touch "$4/platforms/qwindows.dll"
# Simulate a deployment tool also copying a DLL with the same name.
echo other-sqlite > "$4/sqlite3.dll"
MOCK
chmod +x "$fixture/bin/"*

cd "$project"
build=build-windows
dist=build-windows-dist/aowis-controller-windows-x64
archive="$build/aowis-wireguard/libaowis_wireguard.a"
header="$build/aowis-wireguard/libaowis_wireguard.h"
run() { bash ./compile_windows.sh "$@" > "$fixture/build.log" 2>&1 || { cat "$fixture/build.log" >&2; return 1; }; }

# Legacy cache resets once. Distribution and symbol archives still work.
mkdir -p "$build/subproject"
touch "$build/subproject/obsolete.o"
echo old-cache > "$build/CMakeCache.txt"
run
grep -q 'Resetting Windows build tree: new or changed toolchain' "$fixture/build.log"
[[ ! -e "$build/subproject/obsolete.o" && "$(cat "$build/CMakeCache.txt")" == configured ]]
[[ "$(cat "$dist/aowis-server-gui.exe")" == stripped ]]
first_id=$(sha256sum "$build/AOWIS-GUI/aowis-server-gui.exe" | cut -d ' ' -f1)
[[ "$(cat "build-windows-symbols/$first_id/aowis-server-gui.exe")" == exe-one ]]
[[ -f "$dist/libgomp-1.dll" && -f "$dist/platforms/qwindows.dll" && -f "$dist.zip" ]]
[[ "$(cat "$dist/sqlite3.dll")" == native-sqlite ]]
container_name="$(cat container-name)"

# Stable image and engine bytes: preserve all objects, cache and engine mtimes.
echo cached-gui > "$build/CMakeFiles/gui.o"
echo cached-library > "$build/subproject/lib.o"
echo retained-cache > "$build/CMakeCache.txt"
touch -t 202001010000 "$archive" "$header"
archive_mtime=$(stat -c %Y "$archive")
header_mtime=$(stat -c %Y "$header")
touch "$build/deploy/obsolete.dll" "$dist/obsolete.dll"
run
grep -q 'Reusing existing Windows build tree' "$fixture/build.log"
[[ "$(cat "$build/CMakeFiles/gui.o")" == cached-gui && -f "$build/subproject/lib.o" ]]
[[ "$(cat "$build/CMakeCache.txt")" == retained-cache ]]
[[ "$(stat -c %Y "$archive")" == "$archive_mtime" && "$(stat -c %Y "$header")" == "$header_mtime" ]]
[[ ! -e "$dist/obsolete.dll" && ! -e "$build/deploy/obsolete.dll" ]]
[[ "$(cat container-name)" == "$container_name" ]]

# An old image without SQLite must fail before even an explicit clean
# destroys a valid tree; the distribution from the last build survives.
rm "$drive/aowis-deps/include/sqlite3.h"
if bash ./compile_windows.sh --clean > "$fixture/build.log" 2>&1; then
    echo 'Expected missing native SQLite failure' >&2; exit 1
fi
grep -q 'Native Windows SQLite3' "$fixture/build.log"
[[ "$(cat "$build/CMakeFiles/gui.o")" == cached-gui && -f "$dist.zip" ]]
touch "$drive/aowis-deps/include/sqlite3.h"

# Changed engine is published while unchanged C++ objects stay cached.
export MOCK_ENGINE=archive-two MOCK_EXE=exe-two
run
[[ "$(cat "$archive")" == archive-two && "$(stat -c %Y "$archive")" != "$archive_mtime" ]]
[[ "$(stat -c %Y "$header")" == "$header_mtime" && -f "$build/subproject/lib.o" ]]
[[ -f "build-windows-symbols/$first_id/aowis-server-gui.exe" ]]
second_id=$(sha256sum "$build/AOWIS-GUI/aowis-server-gui.exe" | cut -d ' ' -f1)
[[ "$(cat "build-windows-symbols/$second_id/aowis-server-gui.exe")" == exe-two ]]

# Failed Go build must not overwrite the live dependency or publish a deployment.
if MOCK_ENGINE=broken MOCK_FAIL_ENGINE=1 bash ./compile_windows.sh > "$fixture/build.log" 2>&1; then
    echo 'Expected simulated engine failure' >&2; exit 1
fi
[[ "$(cat "$archive")" == archive-two && -f "$build/subproject/lib.o" ]]
[[ -f "$dist.zip" ]]

# Explicit clean removes object files but preserves old debug symbol archives.
run --clean
grep -q 'Resetting Windows build tree: explicit --clean' "$fixture/build.log"
[[ ! -e "$build/subproject/lib.o" && "$(cat "$build/CMakeFiles/gui.o")" == compiled ]]
[[ -f "build-windows-symbols/$first_id/aowis-server-gui.exe" ]]

# Changing the actual Docker image, even under the same tag, resets the tree.
touch "$build/subproject/obsolete.o"
export MOCK_IMAGE_ID=sha256:windows-image-2
run
grep -q 'Resetting Windows build tree: new or changed toolchain' "$fixture/build.log"
[[ ! -e "$build/subproject/obsolete.o" ]]

# Recover when CMake/Ninja metadata is missing.
touch "$build/subproject/obsolete.o"
rm "$build/build.ninja"
run
grep -q 'Resetting Windows build tree: missing CMake/Ninja metadata' "$fixture/build.log"
[[ ! -e "$build/subproject/obsolete.o" ]]

# A successful configure followed by compiler failure retains partial progress.
if MOCK_FAIL_COMPILE=1 bash ./compile_windows.sh --clean > "$fixture/build.log" 2>&1; then
    echo 'Expected simulated compiler failure' >&2; exit 1
fi
echo partial-progress > "$build/CMakeFiles/gui.o"
run
grep -q 'Reusing existing Windows build tree' "$fixture/build.log"
[[ "$(cat "$build/CMakeFiles/gui.o")" == partial-progress ]]

if bash ./compile_windows.sh --invalid >/dev/null 2>&1; then exit 1; fi
[[ "$(cat "$build/CMakeFiles/gui.o")" == partial-progress ]]
bash ./compile_windows.sh --help > /dev/null

echo 'PASS: Windows incremental/clean builds, engine reuse, image invalidation, resume, symbols and deployment.'
