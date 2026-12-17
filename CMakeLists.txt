cmake_minimum_required(VERSION 3.22)

project(AOWIS-SERVER-Standalone LANGUAGES CXX)

include(CTest)

# GUI, MODEL, MAP, and DVMDB all use C++20.
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(AOWIS_STANDALONE_BUILD ON CACHE BOOL "Build AOWIS standalone GUI")

# Only the map core library is needed; don't build its REST server executable.
set(AOWIS_SERVER_MAP_BUILD_SERVER OFF CACHE BOOL
    "Build AOWIS map REST server executable" FORCE)

# DVMDB's engine reaches the filesystem only through its platform layer
# (src/dvmdb_sys.h): libc on Linux/macOS, Win32 handles on Windows. Windows
# and macOS use its built-in SHA-256, so no target-side OpenSSL is needed.
option(AOWIS_STANDALONE_WITH_DVMDB
    "Build and link the DVMDB embedded storage/model libraries" ON)

# In Standalone, GUI owns the single AOWIS-CONFIG build. Register its pinned
# checkout before MAP so MAP can reuse aowis::config without compiling its
# separate nested CONFIG checkout. GUI also reuses the already-created target.
set(_aowis_gui_config_source
    "${CMAKE_CURRENT_SOURCE_DIR}/AOWIS-GUI/external/AOWIS-CONFIG")
if(NOT EXISTS "${_aowis_gui_config_source}/CMakeLists.txt")
    message(FATAL_ERROR
        "GUI's pinned AOWIS-CONFIG checkout is missing. Run "
        "./git_submodule_init.sh (or ./git_submodule_update.sh).")
endif()
add_subdirectory("${_aowis_gui_config_source}"
    "${CMAKE_CURRENT_BINARY_DIR}/aowis-config" EXCLUDE_FROM_ALL)
if(NOT TARGET aowis::config)
    message(FATAL_ERROR "The GUI AOWIS-CONFIG checkout did not provide aowis::config")
endif()

add_subdirectory(AOWIS-SERVER-MAP)

# GUI owns the *only* MODEL CMake target. DVMDB and the GUI's embedded
# EPANET reuse AOWIS::Model rather than building their standalone copies.
set(_aowis_gui_model_source
    "${CMAKE_CURRENT_SOURCE_DIR}/AOWIS-GUI/external/AOWIS-MODEL")
if(NOT EXISTS "${_aowis_gui_model_source}/CMakeLists.txt")
    message(FATAL_ERROR
        "GUI's pinned AOWIS-MODEL checkout is missing. Run "
        "./git_submodule_init.sh (or ./git_submodule_update.sh).")
endif()
add_subdirectory(AOWIS-GUI)
if(NOT TARGET AOWIS::Model)
    message(FATAL_ERROR "GUI did not provide the shared AOWIS::Model target")
endif()
get_target_property(_aowis_model_target AOWIS::Model ALIASED_TARGET)
if(NOT _aowis_model_target)
    set(_aowis_model_target AOWIS::Model)
endif()
get_target_property(_aowis_model_owner ${_aowis_model_target} SOURCE_DIR)
if(NOT _aowis_model_owner STREQUAL _aowis_gui_model_source)
    message(FATAL_ERROR
        "Standalone must use GUI's pinned AOWIS-MODEL, got ${_aowis_model_owner}")
endif()
unset(_aowis_model_target)
unset(_aowis_model_owner)

target_compile_definitions(aowis-server-gui PRIVATE AOWIS_STANDALONE)
target_link_libraries(aowis-server-gui PRIVATE aowis-server-map-core)

# MAP and GUI must reuse the exact CONFIG target created from GUI's pin.
get_target_property(_aowis_config_owner aowis-config SOURCE_DIR)
if(NOT _aowis_config_owner STREQUAL _aowis_gui_config_source)
    message(FATAL_ERROR
        "Standalone must use GUI's pinned AOWIS-CONFIG, got ${_aowis_config_owner}")
endif()
unset(_aowis_config_owner)
unset(_aowis_gui_config_source)

if(AOWIS_STANDALONE_WITH_DVMDB)
    if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/AOWIS-SERVER-DVMDB/CMakeLists.txt")
        message(FATAL_ERROR
            "DVMDB submodule is missing. Run ./git_submodule_init.sh")
    endif()

    # Point DVMDB's codec generator at GUI's pinned Model source tree as well.
    # Its own nested Model submodule is deliberately not checked out/built.
    # A schema mismatch will fail configuration rather than silently mixing
    # two different Model revisions.
    set(AOWIS_DVMDB_MODEL_SOURCE_DIR
        "${_aowis_gui_model_source}"
        CACHE PATH "Shared GUI Model source for DVMDB codec" FORCE)
    set(AOWIS_DVMDB_WITH_MODEL_CODEC ON CACHE BOOL
        "Build DVMDB's canonical Model codec" FORCE)
    # Use the same bounded, tested working-copy routes in a process-owned
    # loopback transport; do not launch the standalone DVMDB daemon.
    set(AOWIS_DVMDB_WITH_HTTP_SERVER ON CACHE BOOL
        "Build DVMDB HTTP transport library" FORCE)

    # DVMDB has an extensive independent test suite. Do not register/build it
    # as part of the normal Standalone GUI build; the GUI/MAP test setting is
    # kept unchanged, and DVMDB can be tested independently in its own repo.
    set(_aowis_saved_build_testing "${BUILD_TESTING}")
    set(BUILD_TESTING OFF)
    add_subdirectory(AOWIS-SERVER-DVMDB EXCLUDE_FROM_ALL)
    set(BUILD_TESTING "${_aowis_saved_build_testing}")
    unset(_aowis_saved_build_testing)

    if(NOT TARGET AOWIS::DvmdbProjectService OR NOT TARGET AOWIS::DvmdbHydraulic)
        message(FATAL_ERROR "DVMDB native project/hydraulic targets were not created")
    endif()
    # The in-process HTTP adapter shares the same native Model and DVMDB
    # service, so Standalone needs no separately started database daemon.
    target_sources(aowis-server-gui PRIVATE
        AOWIS-GUI/src/projects/embedded_dvmdb_host.cpp)
    target_link_libraries(aowis-server-gui PRIVATE
        AOWIS::DvmdbProjectService
        AOWIS::DvmdbHydraulic
        aowis-dvmdb-http)
    target_compile_definitions(aowis-server-gui PRIVATE AOWIS_STANDALONE_DVMDB_ENABLED)
    if(BUILD_TESTING)
        # Qt imported targets created in GUI's subdirectory are scoped there;
        # the Standalone-level smoke-test target needs its own Qt import.
        find_package(Qt6 REQUIRED COMPONENTS Core)
        add_executable(aowis-standalone-embedded-dvmdb-tests
            tests/embedded_dvmdb_host_tests.cpp
            AOWIS-GUI/src/projects/embedded_dvmdb_host.cpp)
        target_include_directories(aowis-standalone-embedded-dvmdb-tests PRIVATE
            "${CMAKE_CURRENT_SOURCE_DIR}/AOWIS-GUI/src")
        target_compile_definitions(aowis-standalone-embedded-dvmdb-tests PRIVATE
            AOWIS_STANDALONE_DVMDB_ENABLED)
        target_link_libraries(aowis-standalone-embedded-dvmdb-tests PRIVATE
            aowis-dvmdb-http Qt6::Core)
        add_test(NAME aowis-standalone-embedded-dvmdb
            COMMAND aowis-standalone-embedded-dvmdb-tests)
        set_tests_properties(aowis-standalone-embedded-dvmdb PROPERTIES
            LABELS "aowis;standalone;working-copy" TIMEOUT 30)
    endif()
    message(STATUS "Standalone DVMDB enabled: shared GUI Model target (single build)")
else()
    message(STATUS "Standalone DVMDB disabled by configuration")
endif()
unset(_aowis_gui_model_source)

# Exercise the real embedded MAP library end-to-end: discover an inherited
# layer from authenticated peers, honor its route, persist its raster tiles,
# restart offline, and enforce local disablement before cache access.
# This deliberately does not launch a GUI or claim to test GPU rendering.
if(BUILD_TESTING)
    find_package(Qt6 REQUIRED COMPONENTS Core Network)
    add_executable(aowis-standalone-map-inherited-tile-runtime-tests
        tests/map_inherited_tile_runtime_tests.cpp)
    target_link_libraries(aowis-standalone-map-inherited-tile-runtime-tests PRIVATE
        aowis-server-map-core Qt6::Core Qt6::Network)
    add_test(NAME aowis-standalone-map-inherited-tile-runtime
        COMMAND aowis-standalone-map-inherited-tile-runtime-tests)
    set_tests_properties(aowis-standalone-map-inherited-tile-runtime PROPERTIES
        LABELS "aowis;standalone;map;cascading" TIMEOUT 30)
endif()

# Register the focused integration build and its exact CTest selection
# together. Component test targets remain available but are not dependencies
# of this target. The optional WireGuard integration is created by the GUI
# only on configurations that can build its real-peer fixture.
if(BUILD_TESTING)
    if(NOT TARGET aowis-standalone-map-provider-bridge-tests)
        message(FATAL_ERROR
            "Standalone requires the GUI/MAP provider bridge test target")
    endif()

    set(_aowis_standalone_integration_targets
        aowis-standalone-map-provider-bridge-tests
        aowis-standalone-map-inherited-tile-runtime-tests)
    set(_aowis_standalone_integration_cases
        aowis-standalone-map-provider-bridge
        aowis-standalone-map-inherited-tile-runtime)

    if(AOWIS_STANDALONE_WITH_DVMDB)
        list(APPEND _aowis_standalone_integration_targets
            aowis-standalone-embedded-dvmdb-tests)
        list(APPEND _aowis_standalone_integration_cases
            aowis-standalone-embedded-dvmdb)
    endif()
    if(TARGET aowis-map-upstream-wireguard-integration-tests)
        list(APPEND _aowis_standalone_integration_targets
            aowis-map-upstream-wireguard-integration-tests)
        list(APPEND _aowis_standalone_integration_cases
            aowis-map-upstream-wireguard-integration)
    endif()

    add_custom_target(aowis-standalone-integration-tests)
    add_dependencies(aowis-standalone-integration-tests
        ${_aowis_standalone_integration_targets})
    string(REPLACE ";" "\n" _aowis_standalone_integration_manifest
        "${_aowis_standalone_integration_cases}")
    file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/aowis-standalone-integration-tests.txt"
        "${_aowis_standalone_integration_manifest}\n")
    unset(_aowis_standalone_integration_targets)
    unset(_aowis_standalone_integration_cases)
    unset(_aowis_standalone_integration_manifest)

    # Preserve the full suite for release validation. GUI's aowis-tests
    # aggregate includes the application and its GUI/Render test binaries;
    # MAP's aggregate covers the embedded map-library tests. DVMDB daemon
    # and MAP REST-server tests stay in their own repositories.
    if(NOT TARGET aowis-tests OR NOT TARGET aowis-server-map-tests)
        message(FATAL_ERROR
            "Standalone needs GUI and MAP test aggregate targets when BUILD_TESTING=ON")
    endif()
    add_custom_target(aowis-standalone-tests)
    add_dependencies(aowis-standalone-tests
        aowis-standalone-integration-tests
        aowis-tests
        aowis-server-map-tests)
endif()
