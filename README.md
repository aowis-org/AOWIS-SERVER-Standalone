# AOWIS-SERVER-Standalone

Meta-repository for building a standalone version of the AOWIS Controller.

The bundled server components are:

* [AOWIS-GUI](https://github.com/aowis-org/AOWIS-GUI) (the Controller)
* [AOWIS-SERVER-MAP](https://github.com/aowis-org/AOWIS-SERVER-MAP) (the Caching Map Tile Server)
* [AOWIS-SERVER-DVMDB](https://github.com/aowis-org/AOWIS-SERVER-DVMDB) (embedded native project and hydraulic storage)

## Build

Make sure you have checked out the Git submodules by running either:

* `./git_submodule_init.sh` to initialize the committed submodule versions and their required dependencies.
* `./git_submodule_update.sh` to update the Standalone components and initialize their required dependencies.

Both scripts initialize the GUI's pinned dependencies, including
`AOWIS-GUI/external/AOWIS-CONFIG`. GUI and embedded MAP share this CONFIG
target; Standalone does not initialize MAP's separate CONFIG checkout.
Linux, macOS and Windows build scripts can initialize GUI's CONFIG pin
if needed.

### One shared Model build

The GUI is configured before DVMDB. It owns the only compiled
`AOWIS::Model` target, located at `AOWIS-GUI/external/AOWIS-MODEL`.
The GUI's embedded EPANET reuses that target, as does embedded DVMDB.
DVMDB's `AOWIS_DVMDB_MODEL_SOURCE_DIR` is forced to this same source tree.
Standalone deliberately does not initialize DVMDB's separate nested MODEL
checkout. Other component-local MODEL pins may exist for independent builds,
but they are not compiled into Standalone. If DVMDB's canonical codec does
not match GUI's pinned MODEL version, CMake stops with an explicit schema
error; update the matching submodule revisions together.

DVMDB's native ProjectService, hydraulic codec and bounded HTTP routes are
linked directly into the Standalone GUI. Standalone starts **no external DVMDB
process**. Instead, the GUI owns a single in-process service and catalogue lock
for every configured local DVMDB directory. It exposes a dynamically allocated
`127.0.0.1` endpoint **only inside the running application** and uses the same
validated project and working-copy routes as the standalone DVMDB server. The
ephemeral endpoint is never stored in the database profile. Native sources,
private drafts, network hydration and fenced autosave share this one owner;
opening a second ProjectService on the same directory is forbidden.

On every platform Standalone always has a personal working database. Whenever
no database is designated personal (first start, or after the personal one was
unticked or removed), the built-in **Local database** (`aowis-standalone-dvmdb`
under the platform's generic data location) is opened as a private repository
and designated; in-session changes are announced. An existing designation is
never replaced, even while that database is unreachable. The built-in database
cannot be unticked while it is personal: select another database as personal
instead. A built-in store already configured shared is never made personal. The repository role and
UUIDv7 are discovered/configured internally, without any input field. Create a project on that database and select **Edit
network**. The editor initializes a private draft and autosaves supported
hydraulic transactions. Reopening **Edit network** after an application restart
loads the persisted candidate. Saving a draft is not yet a local Commit.

The embedded database is built on Linux, Windows and macOS (DVMDB's platform
layer, `src/dvmdb_sys.h`); builds with `-DAOWIS_STANDALONE_WITH_DVMDB=OFF`
retain their existing project and map functionality. On Windows the DVMDB data
directory must be on NTFS/ReFS (the default under `%LOCALAPPDATA%` is). An internal loopback socket is
used for protocol reuse and is accessible to other local processes; it is not
a security boundary or an external server deployment. DVMDB's independent
command-line daemon and benchmark executables are not part of the default
Standalone build. A focused `aowis-standalone-embedded-dvmdb` smoke test
checks identity, role selection, project creation and unborn draft reopening.

The first run of `./git_submodule_init.sh` after applying a ZIP patch registers
the DVMDB gitlink (Git cannot store a gitlink inside a ZIP). Review and commit
`.gitmodules` and `AOWIS-SERVER-DVMDB` in your Standalone Git repository.
Do not run `git submodule update --init --recursive` at the Standalone root if
you want to avoid fetching DVMDB's redundant Model checkout.

### Linux

After that, you can compile the project by running:

    compile_linux.sh

from the project root. Install Qt 6 development packages, OpenSSL development
libraries (`libssl-dev` on Debian/Ubuntu), libtiff, a C++20 compiler, CMake,
Ninja and Python 3. DVMDB is enabled by default on every platform; pass
`-DAOWIS_STANDALONE_WITH_DVMDB=OFF` to CMake for a GUI/MAP-only build.

### Linux test suite

The default test run builds and executes only the integration tests specific
to the Standalone application:

```sh
./compile_linux_tests.sh
```

These cover the GUI/MAP provider bridge, inherited MAP tile runtime, embedded
DVMDB host (when enabled), and MAP upstream WireGuard integration (when the
GUI creates that target). CMake verifies the shared MODEL and CONFIG target
ownership at configuration time. Only these test executables and their
transitive libraries are built, not all the individual component tests or
the GUI application. Build and launch the application with `./compile_linux.sh`.

For full combined validation, including the GUI executable and GUI/Render
and MAP-library test suites:

```sh
./compile_linux_tests.sh --full
```

Both modes use `build-linux-tests/` (separate from the normal application
build). They also accept `--debug`, `--release` and `--both`, using separate
directories per explicit configuration, for example
`./compile_linux_tests.sh --full --both`. Switching between focused and full
runs reuses the already built targets in the selected directory.

The focused runner checks exactly the CMake-generated test manifest and
requires every selected executable to be available before running any test.
The full runner retains GUI's AOWIS-labelled CTest preflight. Any failed
configuration, build, missing test or failing test produces a nonzero exit
status. Standalone still does not build the independent MAP REST daemon or
DVMDB daemon test suites; run each component's own test script separately.

Standalone also registers `aowis-standalone-map-inherited-tile-runtime`. It uses
local authenticated HTTP MAP peers to verify a selected inherited provider,
CONFIG-backed routing, durable raster-cache reuse after an offline restart,
prohibited direct-origin fallback and cache denial while disabled. It makes
**no external requests** and is independent of a display/GPU. A passing result
does **not** prove the GUI visibly rendered the imagery; verify that separately
in the running Standalone app.

To repeat a focused test after building the suite:

```sh
ctest --test-dir build-linux-tests --output-on-failure \
  -R '^aowis-standalone-map-provider-bridge$'
```


### Windows / macOS

For cross-compiling from Linux, you can use a Docker-based setup.

Both cross-builds include the embedded DVMDB. Windows and macOS use DVMDB's
built-in SHA-256, so neither Docker image needs a target-side OpenSSL; the
Windows build links only the system `bcrypt` and `ws2_32` libraries in
addition. The previous Intel-mac-only limitation still applies.

#### Prepare the Docker Container

Run:

* Windows: `tools/qt-windows/docker_build.sh`
* macOS: `tools/qt-macos/docker_build.sh`

This will pull a Docker container and install the required additional Qt dependencies inside it.

The Windows image also contains Go and the MinGW-w64 cross compiler:
`compile_windows.sh` cross-builds AOWIS-NETWORK's embedded WireGuard engine
with them before the Wine/MinGW build and links it into the GUI. The build
container uses host networking; Go modules and Go's build cache live in the
Docker volume `aowis-windows-go-cache`. The image also carries a Windows
Python (embeddable package) for MODEL's configure-time codec check. After pulling this change, rebuild
the image once with `tools/qt-windows/docker_build.sh`; the Qt layers stay cached.

MAP also requires native SQLite3 development files. The Windows image
builds the pinned SQLite 3.55.0 amalgamation into `C:/aowis-deps` (headers,
MinGW import library and `sqlite3.dll`), verifies its upstream SHA3-256
checksum, and tests Windows CMake discovery, linking and runtime queries
under Wine. This is separate from Qt's QSQLITE plugin. Existing images
must be rebuilt once to add SQLite; the new layer is appended after the
existing toolchain layers. The DLL is included in the distribution.

#### Build for Windows / macOS using the prepared Docker Container

After you have prepared the Docker container, run:

* Windows: `compile_windows.sh`
* macOS: `compile_macos.sh`

from the project root to build AOWIS-SERVER-Standalone for Windows or macOS.

The build results can be found in:

* Windows: `build-windows-dist/`
* macOS: `build-macos-dist/`

These directories should also contain zip files ready for distribution.

Windows uses incremental Ninja builds by default:

```bash
./compile_windows.sh          # reuse existing object files
./compile_windows.sh --clean  # rebuild from scratch
```

The first run with this tooling resets an unstamped legacy build tree once.
Afterwards the CMake cache and objects are retained unless the actual Docker
image ID/Wine toolchain path changes, CMake/Ninja metadata is missing, or
`--clean` is requested. Failed compilation can resume; unchanged WireGuard
archives retain their timestamps. Deployment files and the distribution ZIP
are still regenerated after each successful build. Debug symbol archives are
retained independently. Docker rejects parallel build containers for the same
checkout. Test the build-script lifecycle without Docker or Qt using
`bash tests/windows_incremental_build_test.sh`.

#### Windows crash reports (end-user support)

Windows distributions are built with `RelWithDebInfo` (optimized with MinGW
DWARF debug information). The normal `aowis-server-gui.exe` launch is unchanged.
The distribution also contains `aowis-support.cmd`: double-click this file,
use the GUI normally, and copy the CMD contents to support after a crash.
The console remains open after the application exits. No debugger installation
or administrator rights are required for debugging this newly launched process.
Qt stderr logging is enabled for this session; native debugger messages are
also forwarded. An independent Windows debugger reports second-chance
(unhandled) exceptions, access type/address when available, and the faulting
thread's stack with module-relative addresses. Handled exceptions are passed
through normally. Stack unwinding is best effort, particularly after stack
corruption or in third-party code. A process killed externally, a hang, or an
explicit exit may only show an exit code, not an exception stack. Closing the
support console can terminate the debugged process. Review logs for private
information before sharing; nothing is automatically uploaded.

For developers, `compile_windows.sh` retains the unstripped GUI PE in
`build-windows-symbols/<build-id>/aowis-server-gui.exe`, outside the distribution
ZIP and outside the build tree reset on clean builds. The build ID is printed
by the support CMD and is the SHA-256 of that exact unstripped PE. Back up this
archive for each release; do not substitute a newly compiled executable.
The deployed executable has only its debug sections stripped. Qt/vendor DLLs
may not have source symbols available, and optimized frames can be incomplete.

To resolve an `aowis-server-gui.exe+0xRVA` frame on Linux, use the matching
unstripped executable and MinGW binutils (`binutils-mingw-w64-x86-64` on Debian):

```bash
BUILD_ID=replace_with_reported_build_id
EXE="build-windows-symbols/$BUILD_ID/aowis-server-gui.exe"
# Find the preferred PE ImageBase (not the ASLR runtime load address).
x86_64-w64-mingw32-objdump -p "$EXE" | grep ImageBase
# Example only: ImageBase 0x140000000 and reported RVA 0x123456.
x86_64-w64-mingw32-addr2line -e "$EXE" -a -f -C -i 0x140123456
```

Use the actual image base plus the reported RVA. Caller return addresses may
need subtracting one byte for the calling instruction. Symbols are not a full
memory dump; local values and other threads are not captured by this launcher.

### WebAssembly

While [AOWIS-GUI](https://github.com/aowis-org/AOWIS-GUI) can be built for WebAssembly, this standalone version cannot, because most of the bundled server components have dependencies and requirements that are not compatible with WebAssembly. For example, the tile server caches map tiles to the filesystem to reduce internet traffic, which is important for AOWIS deployments in regions with limited or expensive internet connectivity.
If you want to use the GUI in the browser, you need to set up and use the full server infrastructure instead.
