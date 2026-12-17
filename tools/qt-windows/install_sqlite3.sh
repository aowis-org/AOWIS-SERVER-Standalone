#!/usr/bin/env bash
# Build the native SQLite C API used directly by AOWIS-SERVER-MAP. Qt's
# QSQLITE plugin does not supply the development files for FindSQLite3.
set -euo pipefail

# SQLite 3.55.0, released 2026-12-07. The upstream download page publishes
# SHA3-256 (not SHA-256): https://sqlite.org/download.html
sqlite_version=3.55.0
sqlite_release=3550000
sqlite_year=2026
sqlite_sha3=d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214
prefix="${WINEPREFIX:?WINEPREFIX is required}/drive_c/aowis-deps"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT

archive="$stage/sqlite-amalgamation-$sqlite_release.zip"
curl --fail --location --retry 4 --retry-delay 5 --silent --show-error \
    -o "$archive" "https://www.sqlite.org/$sqlite_year/sqlite-amalgamation-$sqlite_release.zip"
python3 - "$archive" "$sqlite_sha3" <<'PY'
import hashlib
import pathlib
import sys

actual = hashlib.sha3_256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest()
if actual != sys.argv[2]:
    raise SystemExit(f"SQLite source SHA3-256 mismatch: {actual}")
print(f"Verified SQLite source SHA3-256: {actual}")
PY
unzip -q "$archive" -d "$stage"
source_dir="$stage/sqlite-amalgamation-$sqlite_release"

# Use the already-installed MSVCRT MinGW cross compiler used for the Go
# engine. SQLite is a C ABI, and this yields a Windows x64 DLL and a GNU
# import library consumable by the Qt-pinned MinGW compiler under Wine.
install -d "$prefix/include" "$prefix/lib" "$prefix/bin"
install -m 0644 "$source_dir/sqlite3.h" "$source_dir/sqlite3ext.h" "$prefix/include/"
x86_64-w64-mingw32-gcc-posix -O2 -shared -static-libgcc \
    -DSQLITE_THREADSAFE=1 '-DSQLITE_API=__declspec(dllexport)' \
    "$source_dir/sqlite3.c" -o "$prefix/bin/sqlite3.dll" \
    "-Wl,--out-implib,$prefix/lib/libsqlite3.dll.a"
test -s "$prefix/bin/sqlite3.dll"
test -s "$prefix/lib/libsqlite3.dll.a"

# Exercise the exact Windows CMake FindSQLite3 discovery/link path used by
# MAP, not the Linux host's SQLite installation or Qt's internal plugin.
probe="$stage/probe"
mkdir -p "$probe"
cat > "$probe/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.22)
project(AOWISWindowsSQLiteProbe LANGUAGES C)
find_package(SQLite3 3.24 REQUIRED)
add_executable(aowis-sqlite-probe main.c)
target_link_libraries(aowis-sqlite-probe PRIVATE SQLite::SQLite3)
CMAKE
cat > "$probe/main.c" <<'C'
#include <sqlite3.h>
#include <stdio.h>

int main(void)
{
    sqlite3 *db = NULL;
    int rc;
    if (sqlite3_libversion_number() != SQLITE_VERSION_NUMBER ||
        !sqlite3_threadsafe())
        return 1;
    rc = sqlite3_open(":memory:", &db);
    if (rc == SQLITE_OK)
        rc = sqlite3_exec(db, "CREATE TABLE tiles(id INTEGER PRIMARY KEY, data BLOB);"
                             "INSERT INTO tiles VALUES(1, X'01');"
                             "INSERT INTO tiles VALUES(1, X'02') "
                             "ON CONFLICT(id) DO UPDATE SET data=excluded.data;",
                          NULL, NULL, NULL);
    if (rc != SQLITE_OK)
        fprintf(stderr, "SQLite probe: %s\n", db ? sqlite3_errmsg(db) : "open failed");
    if (db)
        sqlite3_close(db);
    if (rc == SQLITE_OK)
        printf("Windows SQLite %s verified\n", sqlite3_libversion());
    return rc == SQLITE_OK ? 0 : 1;
}
C
(
    cd "$probe"
    qt-cmake . -G Ninja -B build-windows \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH=C:/aowis-deps
    cmake --build build-windows --parallel 2
    cp "$prefix/bin/sqlite3.dll" build-windows/
    cd build-windows
    wine ./aowis-sqlite-probe.exe
)
echo "=== Installed SQLite $sqlite_version for Windows x64 ==="
