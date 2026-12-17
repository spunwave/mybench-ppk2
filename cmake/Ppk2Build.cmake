# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Martin Dolez

# Build helpers, the same as libmybench's cmake/LibmybenchModule.cmake.

function(ppk2_warnings tgt)
    if(MSVC)
        target_compile_options(${tgt} PRIVATE /W4)
        target_compile_definitions(${tgt} PRIVATE _CRT_SECURE_NO_WARNINGS)
        if(PPK2_WERROR)
            target_compile_options(${tgt} PRIVATE /WX)
        endif()
    else()
        target_compile_options(${tgt} PRIVATE -Wall -Wextra -Wpedantic -Wshadow -Wconversion
            -Wno-sign-conversion -Wstrict-prototypes -Wmissing-prototypes)
        if(PPK2_WERROR)
            target_compile_options(${tgt} PRIVATE -Werror)
        endif()
    endif()
endfunction()

# ppk2_plugin(<target>): make a MODULE library a libmybench plugin file, lmb-<name>.<ext>
# (plugin.h): no "lib" prefix, hidden visibility, and only lmb_plugin_entry exported, so two
# plugins never clash over a symbol and nothing inside one is an interface. Release builds also
# get link-time optimisation and are stripped. The plugin links nothing of libmybench.
function(ppk2_plugin tgt)
    set_target_properties(${tgt} PROPERTIES PREFIX "" C_VISIBILITY_PRESET hidden
        POSITION_INDEPENDENT_CODE ON)
    if(APPLE)
        set_target_properties(${tgt} PROPERTIES SUFFIX ".dylib")
    endif()
    target_compile_definitions(${tgt} PRIVATE LIBMYBENCH_STATIC)
    set(_cfg $<OR:$<CONFIG:Release>,$<CONFIG:MinSizeRel>>)
    if(APPLE)
        set(_list ${CMAKE_CURRENT_BINARY_DIR}/${tgt}-exports.txt)
        file(WRITE ${_list} "_lmb_plugin_entry\n")
        target_link_options(${tgt} PRIVATE "LINKER:-exported_symbols_list,${_list}" $<${_cfg}:LINKER:-x>)
    elseif(NOT WIN32 AND NOT EMSCRIPTEN)
        set(_map ${CMAKE_CURRENT_BINARY_DIR}/${tgt}.map)
        file(WRITE ${_map} "LMB_PLUGIN {\n  global: lmb_plugin_entry;\n  local: *;\n};\n")
        target_link_options(${tgt} PRIVATE "LINKER:--version-script=${_map}" "LINKER:--no-undefined"
            $<${_cfg}:LINKER:-s>)
    elseif(MINGW)
        target_link_options(${tgt} PRIVATE $<${_cfg}:LINKER:-s>)
    endif()
    include(CheckIPOSupported)
    check_ipo_supported(RESULT _ipo OUTPUT _ipo_msg LANGUAGES C)
    if(_ipo)
        set_target_properties(${tgt} PROPERTIES INTERPROCEDURAL_OPTIMIZATION_RELEASE ON
            INTERPROCEDURAL_OPTIMIZATION_MINSIZEREL ON)
    endif()
endfunction()
