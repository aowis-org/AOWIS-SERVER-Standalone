#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

usage() {
    cat <<'USAGE'
Usage: ./compile_linux_tests.sh [--full] [--debug | --release | --both]

  (no option)  Build/run only Standalone integration tests in build-linux-tests.
  --full       Build/run the complete combined AOWIS suite (including the GUI).
  --debug      Use the independent build-linux-tests-debug directory.
  --release    Use the independent build-linux-tests-release directory.
  --both       Build and test Debug and Release; fail if either fails.

The focused suite tests embedded MAP/DVMDB and Standalone-only GUI bridges.
It builds their transitive libraries, not the unrelated component test
executables or the GUI application. Use ./compile_linux.sh for the application.
Both modes reuse the same build directory for the chosen configuration.
The DVMDB daemon suite and MAP REST-server tests remain in their own repos.

Environment:
  AOWIS_LINUX_LINKER  lld (default) or system
USAGE
}

scope=integration
configuration=""
for arg in "$@"; do
    case "$arg" in
        --full)
            if [[ "$scope" == full ]]; then usage >&2; exit 2; fi
            scope=full
            ;;
        --debug|--release|--both)
            if [[ -n "$configuration" ]]; then usage >&2; exit 2; fi
            configuration="$arg"
            ;;
        --help|-h)
            if [[ $# -ne 1 ]]; then usage >&2; exit 2; fi
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
done

# Use the same pinned linker selection and CTest preflight as AOWIS-GUI,
# rather than maintaining duplicate implementations in the meta-repository.
GUI_TOOLS="${PROJECT_DIR}/AOWIS-GUI/tools"
if [[ ! -f "${GUI_TOOLS}/linux_linker.sh" ||
      ! -f "${GUI_TOOLS}/ctest_preflight.py" ]]; then
    printf 'ERROR: GUI test tooling is missing; initialize the GUI submodule first.\n' >&2
    exit 1
fi
source "${GUI_TOOLS}/linux_linker.sh"
LINKER_FLAGS="$(aowis_linux_executable_linker_flags)"

# Match compile_linux.sh: Standalone must share GUI's pinned CONFIG checkout,
# never silently initialize or build MAP's second CONFIG copy.
if [[ ! -f "${PROJECT_DIR}/AOWIS-GUI/external/AOWIS-CONFIG/CMakeLists.txt" ]]; then
    (cd -- "${PROJECT_DIR}/AOWIS-GUI" && bash ./git_submodule_init.sh --config)
fi

run_suite() {
    local build_dir="$1"
    local build_type="$2"
    local -a cmake_args=(
        -S "${PROJECT_DIR}"
        -B "${build_dir}"
        -G Ninja
        -DBUILD_TESTING=ON
        -DCMAKE_COLOR_DIAGNOSTICS=ON
        "-DCMAKE_EXE_LINKER_FLAGS=${LINKER_FLAGS}"
    )
    if [[ -n "${build_type}" ]]; then
        cmake_args+=("-DCMAKE_BUILD_TYPE=${build_type}")
    fi

    printf '=== Standalone AOWIS %s tests: %s ===\n' "$scope" "${build_type:-existing configuration}"
    if ! cmake "${cmake_args[@]}"; then
        printf 'ERROR: Standalone test configuration failed; no tests were run.\n' >&2
        return 1
    fi

    local build_target=aowis-standalone-integration-tests
    if [[ "$scope" == full ]]; then
        build_target=aowis-standalone-tests
    fi

    if ! cmake --build "${build_dir}" --target "$build_target" --parallel; then
        printf 'ERROR: Standalone or test build failed; no tests were run.\n' >&2
        return 1
    fi

    if [[ "$scope" == full ]]; then
        if ! python3 "${GUI_TOOLS}/ctest_preflight.py" "${build_dir}"; then
            printf 'ERROR: Test preflight failed; no tests were run.\n' >&2
            return 1
        fi
        ctest --test-dir "${build_dir}" --output-on-failure --no-tests=error -L '^aowis$'
    else
        python3 "${PROJECT_DIR}/tools/run_standalone_integration_tests.py" "${build_dir}"
    fi
}

case "$configuration" in
    '') run_suite "${PROJECT_DIR}/build-linux-tests" '' ;;
    --debug) run_suite "${PROJECT_DIR}/build-linux-tests-debug" Debug ;;
    --release) run_suite "${PROJECT_DIR}/build-linux-tests-release" Release ;;
    --both)
        run_suite "${PROJECT_DIR}/build-linux-tests-debug" Debug
        run_suite "${PROJECT_DIR}/build-linux-tests-release" Release
        ;;
esac
