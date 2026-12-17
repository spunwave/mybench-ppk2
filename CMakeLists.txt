# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Martin Dolez
#
# mybench-ppk2: the Nordic Power Profiler Kit II for libmybench. Plain C11.
#
# Built twice:
#   - lmb-ppk2, the libmybench plugin (lib/libmybench/plugins): the family, the simulator, the
#     serial transport and miniz, all inside, linking nothing of libmybench;
#   - mybench_ppk2::ppk2 (libmybench::ppk2 inside a parent project), a library for applications
#     that link the family statically (WebAssembly, tests) or use the .ppk2 file format and the
#     device layer directly.
#
# Needs libmybench: an installed one (find_package(libmybench), -DCMAKE_PREFIX_PATH=<its prefix>),
# or the libmybench targets of a parent project that added libmybench before this folder.
cmake_minimum_required(VERSION 3.16)
project(mybench-ppk2 VERSION 0.4.0 LANGUAGES C)

# Plain C: no Qt code generators when a Qt parent project (mybench) turns them on for everything.
set(CMAKE_AUTOMOC OFF)
set(CMAKE_AUTORCC OFF)
set(CMAKE_AUTOUIC OFF)

set(_ppk2_top OFF)
if(CMAKE_SOURCE_DIR STREQUAL PROJECT_SOURCE_DIR)
    set(_ppk2_top ON)
endif()
option(PPK2_PLUGIN "Build the plugin lmb-ppk2" ON)
option(PPK2_SERIAL "Build the serial transport and the device layer (real PPK2s)" ON)
option(PPK2_BUILD_TESTS "Build the unit tests" ${_ppk2_top})
option(PPK2_BUILD_TOOLS "Build ppk2-tool" ${_ppk2_top})
option(PPK2_WERROR "Treat warnings as errors" OFF)
option(PPK2_FUZZ "Build libFuzzer targets (clang only)" OFF)

if(NOT CMAKE_C_STANDARD)
    set(CMAKE_C_STANDARD 11)
    set(CMAKE_C_STANDARD_REQUIRED ON)
    set(CMAKE_C_EXTENSIONS OFF)
endif()
set(CMAKE_C_VISIBILITY_PRESET hidden)
include(GNUInstallDirs)
if(_ppk2_top AND NOT DEFINED CMAKE_INSTALL_RPATH)
    if(APPLE)
        set(CMAKE_INSTALL_RPATH "@loader_path/../${CMAKE_INSTALL_LIBDIR};@loader_path")
    elseif(UNIX)
        set(CMAKE_INSTALL_RPATH "\$ORIGIN/../${CMAKE_INSTALL_LIBDIR};\$ORIGIN")
    endif()
endif()
# Windows finds DLLs next to the executable: tests and tools in one bin/ with the libraries.
if(WIN32 AND _ppk2_top AND NOT CMAKE_RUNTIME_OUTPUT_DIRECTORY)
    set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${PROJECT_BINARY_DIR}/bin)
endif()
include(cmake/Ppk2Build.cmake)

if(NOT TARGET libmybench::core)
    find_package(libmybench 0.4 REQUIRED CONFIG)
endif()

if(PPK2_FUZZ)
    # A plugin cannot carry the sanitizer runtime: fuzzing builds link the family statically.
    set(PPK2_PLUGIN OFF)
    add_compile_options(-fsanitize=fuzzer-no-link)
endif()
if(PPK2_BUILD_TESTS)
    enable_testing()
endif()

# Vendored miniz (MIT): the .ppk2 archives. An object library, built without our warning flags.
add_library(mybench_ppk2_miniz OBJECT third_party/miniz/miniz.c)
target_include_directories(mybench_ppk2_miniz PRIVATE third_party/miniz)
target_compile_definitions(mybench_ppk2_miniz PRIVATE MINIZ_NO_ZLIB_COMPATIBLE_NAMES _LARGEFILE64_SOURCE)
set_target_properties(mybench_ppk2_miniz PROPERTIES POSITION_INDEPENDENT_CODE ON C_VISIBILITY_PRESET hidden)
if(MSVC)
    target_compile_options(mybench_ppk2_miniz PRIVATE /w)
else()
    target_compile_options(mybench_ppk2_miniz PRIVATE -w)
endif()

set(_serial_dir ${PROJECT_SOURCE_DIR}/transports/serial)
set(_serial_sources)
set(_serial_libs)
if(PPK2_SERIAL)
    if(WIN32)
        set(_serial_sources ${_serial_dir}/src/serial_common.c ${_serial_dir}/src/serial_win32.c)
        set(_serial_libs setupapi cfgmgr32)
    else()
        set(_serial_sources ${_serial_dir}/src/serial_common.c ${_serial_dir}/src/serial_posix.c)
        if(APPLE)
            set(_serial_libs "-framework IOKit" "-framework CoreFoundation")
        endif()
    endif()
    set(_ppk2_dev_sources src/ppk2_dev.c)   # the device layer needs the serial transport
endif()
set(_ppk2_sources
    ${_ppk2_dev_sources}
    src/ppk2_ctl.c
    src/ppk2_family.c
    src/ppk2_file.c
    src/ppk2_meta.c
    src/ppk2_sim.c
    src/ppk2_stream.c
    src/text.c)

# --- the library: mybench_ppk2::ppk2 -----------------------------------------------------------
add_library(mybench_ppk2 ${_ppk2_sources} ${_serial_sources} $<TARGET_OBJECTS:mybench_ppk2_miniz>)
add_library(mybench_ppk2::ppk2 ALIAS mybench_ppk2)
if(NOT _ppk2_top)
    add_library(libmybench::ppk2 ALIAS mybench_ppk2)   # its name while it was part of libmybench
endif()
target_include_directories(mybench_ppk2
    PUBLIC $<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/include>
           $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
    PRIVATE src third_party/miniz)
target_link_libraries(mybench_ppk2 PUBLIC libmybench::core PRIVATE ${_serial_libs})
target_compile_definitions(mybench_ppk2 PRIVATE LIBMYBENCH_BUILDING MINIZ_NO_ZLIB_COMPATIBLE_NAMES
    LMB_PPK2_VERSION="${PROJECT_VERSION}")
if(PPK2_SERIAL)
    target_include_directories(mybench_ppk2
        PUBLIC $<BUILD_INTERFACE:${_serial_dir}/include>
        PRIVATE ${_serial_dir}/src)
    target_compile_definitions(mybench_ppk2 PRIVATE LMB_PPK2_HAVE_SERIAL)
endif()
if(NOT WIN32)
    find_package(Threads REQUIRED)
    target_link_libraries(mybench_ppk2 PRIVATE Threads::Threads)
endif()
if(NOT MSVC)
    target_link_libraries(mybench_ppk2 PUBLIC m)
endif()
ppk2_warnings(mybench_ppk2)
set_target_properties(mybench_ppk2 PROPERTIES OUTPUT_NAME mybench-ppk2 EXPORT_NAME ppk2
    VERSION ${PROJECT_VERSION} SOVERSION ${PROJECT_VERSION_MAJOR}.${PROJECT_VERSION_MINOR})

# --- the plugin: lmb-ppk2 ---------------------------------------------------------------------
if(PPK2_PLUGIN AND NOT EMSCRIPTEN)
    # src/core/sys.c: libmybench's driver.h helpers (mutex, clock, sleep), a private copy.
    add_library(mybench_ppk2_plugin MODULE ${_ppk2_sources} ${_serial_sources} src/core/sys.c
        $<TARGET_OBJECTS:mybench_ppk2_miniz>)
    target_include_directories(mybench_ppk2_plugin PRIVATE include src third_party/miniz)
    # libmybench's headers only (libmybench::base is an interface target: nothing is linked).
    target_link_libraries(mybench_ppk2_plugin PRIVATE libmybench::base ${_serial_libs})
    target_compile_definitions(mybench_ppk2_plugin PRIVATE LMB_PPK2_PLUGIN MINIZ_NO_ZLIB_COMPATIBLE_NAMES
        LMB_PPK2_VERSION="${PROJECT_VERSION}")
    if(PPK2_SERIAL)
        target_include_directories(mybench_ppk2_plugin PRIVATE ${_serial_dir}/include ${_serial_dir}/src)
        target_compile_definitions(mybench_ppk2_plugin PRIVATE LMB_PPK2_HAVE_SERIAL)
    endif()
    if(NOT WIN32)
        find_package(Threads REQUIRED)
        target_link_libraries(mybench_ppk2_plugin PRIVATE Threads::Threads)
    endif()
    if(NOT MSVC)
        target_link_libraries(mybench_ppk2_plugin PRIVATE m)
    endif()
    ppk2_warnings(mybench_ppk2_plugin)
    ppk2_plugin(mybench_ppk2_plugin)
    set_target_properties(mybench_ppk2_plugin PROPERTIES OUTPUT_NAME lmb-ppk2
        LIBRARY_OUTPUT_DIRECTORY $<1:${PROJECT_BINARY_DIR}/plugins>)   # $<1:>: no Debug/ or Release/ below it
    install(TARGETS mybench_ppk2_plugin
        LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}/libmybench/plugins
        RUNTIME DESTINATION ${CMAKE_INSTALL_LIBDIR}/libmybench/plugins)
endif()

# --- tests --------------------------------------------------------------------------------------
if(PPK2_BUILD_TESTS)
    add_executable(ppk2_tests tests/test_ppk2.c src/text.c)
    target_include_directories(ppk2_tests PRIVATE src)
    target_link_libraries(ppk2_tests PRIVATE mybench_ppk2)
    ppk2_warnings(ppk2_tests)
    add_test(NAME ppk2 COMMAND ppk2_tests)

    # .ppk2 files. Builds hand-made archives with miniz, so it compiles its own copy (the
    # library's is hidden in shared builds).
    add_executable(ppk2_file_tests tests/test_ppk2_file.c $<TARGET_OBJECTS:mybench_ppk2_miniz>)
    target_include_directories(ppk2_file_tests PRIVATE third_party/miniz)
    # Its own folder: ppk2_tool_roundtrip writes roundtrip.ppk2 too, and ctest -j runs both at once.
    file(MAKE_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/file-tests)
    target_compile_definitions(ppk2_file_tests PRIVATE MINIZ_NO_ZLIB_COMPATIBLE_NAMES
        PPK2_TEST_TMPDIR="${CMAKE_CURRENT_BINARY_DIR}/file-tests")
    target_link_libraries(ppk2_file_tests PRIVATE mybench_ppk2)
    ppk2_warnings(ppk2_file_tests)
    add_test(NAME ppk2_file COMMAND ppk2_file_tests)

    # The device layer against a simulated PPK2 behind a pseudo-terminal (POSIX only).
    if(UNIX AND PPK2_SERIAL)
        find_package(Threads REQUIRED)
        add_executable(ppk2_dev_tests tests/test_ppk2_dev.c tools/sim_port.c)
        target_include_directories(ppk2_dev_tests PRIVATE tools)
        target_link_libraries(ppk2_dev_tests PRIVATE mybench_ppk2 Threads::Threads)
        ppk2_warnings(ppk2_dev_tests)
        add_test(NAME ppk2_dev COMMAND ppk2_dev_tests)
        set_tests_properties(ppk2_dev PROPERTIES TIMEOUT 60)
    endif()
    # The family adapter on the simulator: facets, streaming, error paths.
    add_executable(ppk2_family_tests tests/test_ppk2_family.c)
    target_link_libraries(ppk2_family_tests PRIVATE mybench_ppk2)
    if(UNIX)
        find_package(Threads REQUIRED)
        target_link_libraries(ppk2_family_tests PRIVATE Threads::Threads)
    endif()
    ppk2_warnings(ppk2_family_tests)
    add_test(NAME ppk2_family COMMAND ppk2_family_tests)
    set_tests_properties(ppk2_family PROPERTIES TIMEOUT 60)

    # libmybench's generic client lmb-tool, with the plugin built here: list, info, a stream.
    if(TARGET mybench_ppk2_plugin)
        if(TARGET lmb-tool)
            set(_lmb_tool $<TARGET_FILE:lmb-tool>)
        else()
            find_program(LMB_TOOL lmb-tool HINTS ${libmybench_DIR}/../../../${CMAKE_INSTALL_BINDIR}
                DOC "libmybench's lmb-tool, for the plugin test")
            if(NOT LMB_TOOL)
                message(FATAL_ERROR "lmb-tool not found (install libmybench with its tools, or set LMB_TOOL)")
            endif()
            set(_lmb_tool ${LMB_TOOL})
        endif()
        add_test(NAME lmb_tool_plugin COMMAND ${CMAKE_COMMAND} -DTOOL=${_lmb_tool}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/tests/lmb_tool_smoke.cmake)
        # Only the plugin of this build: LMB_PLUGIN_PATH, and no simulator compiled into the tool.
        set_tests_properties(lmb_tool_plugin PROPERTIES TIMEOUT 60
            ENVIRONMENT "LMB_PLUGIN_PATH=$<TARGET_FILE_DIR:mybench_ppk2_plugin>")
    endif()
endif()

# --- ppk2-tool ----------------------------------------------------------------------------------
if(PPK2_BUILD_TOOLS)
    add_executable(ppk2-tool tools/ppk2_tool.c)
    target_link_libraries(ppk2-tool PRIVATE mybench_ppk2)
    if(UNIX)
        find_package(Threads REQUIRED)
        target_sources(ppk2-tool PRIVATE tools/sim_port.c)
        target_link_libraries(ppk2-tool PRIVATE Threads::Threads)
    endif()
    ppk2_warnings(ppk2-tool)
    install(TARGETS ppk2-tool RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
    if(PPK2_BUILD_TESTS)
        # Round trip through the tool: simulate a capture, decode it, check the summary line.
        add_test(NAME ppk2_tool_roundtrip COMMAND ${CMAKE_COMMAND}
            -DTOOL=$<TARGET_FILE:ppk2-tool> -DWORK=${CMAKE_CURRENT_BINARY_DIR}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/tests/tool_roundtrip.cmake)
    endif()
endif()

# --- fuzzing ------------------------------------------------------------------------------------
if(PPK2_FUZZ)
    foreach(f meta stream file)
        add_executable(ppk2_fuzz_${f} tests/fuzz_${f}.c)
        target_link_libraries(ppk2_fuzz_${f} PRIVATE mybench_ppk2)
        target_compile_options(ppk2_fuzz_${f} PRIVATE -fsanitize=fuzzer,address,undefined)
        target_link_options(ppk2_fuzz_${f} PRIVATE -fsanitize=fuzzer,address,undefined)
    endforeach()
endif()

# --- install: headers, library, CMake package ---------------------------------------------------
if(_ppk2_top)
    install(TARGETS mybench_ppk2 EXPORT mybench-ppk2Targets
        ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
        LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
        RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
    install(DIRECTORY include/libmybench DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
    if(PPK2_SERIAL)
        install(DIRECTORY ${_serial_dir}/include/libmybench DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
    endif()
    include(CMakePackageConfigHelpers)
    install(EXPORT mybench-ppk2Targets NAMESPACE mybench_ppk2::
            DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/mybench-ppk2)
    configure_package_config_file(cmake/mybench-ppk2Config.cmake.in
        ${CMAKE_CURRENT_BINARY_DIR}/mybench-ppk2Config.cmake
        INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/mybench-ppk2)
    write_basic_package_version_file(${CMAKE_CURRENT_BINARY_DIR}/mybench-ppk2ConfigVersion.cmake
        COMPATIBILITY SameMinorVersion)
    install(FILES ${CMAKE_CURRENT_BINARY_DIR}/mybench-ppk2Config.cmake
                  ${CMAKE_CURRENT_BINARY_DIR}/mybench-ppk2ConfigVersion.cmake
            DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/mybench-ppk2)
    install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/mybench-ppk2)
endif()
