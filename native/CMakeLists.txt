# 循造终端后端 — HarmonyOS / OpenHarmony NDK
# 仅终端核心，不含 QEMU/HiSH/Agent
cmake_minimum_required(VERSION 3.5.0)
project(xunzao_terminal)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

set(QJS_DIR ${NATIVERENDER_ROOT_PATH}/third_party/quickjs)
set(PKPY_DIR ${NATIVERENDER_ROOT_PATH}/third_party/pocketpy)

add_library(xunzaoterm SHARED
    napi_init.cpp
    xunzao_term_core.c
    xunzao_term_spawn.c
    xunzao_archive.c
    xunzao_runtime.c
    xunzao_java_mini.c
    xunzao_elf_inspect.c
    ${PKPY_DIR}/pocketpy.c
    ${QJS_DIR}/cutils.c
    ${QJS_DIR}/dtoa.c
    ${QJS_DIR}/libregexp.c
    ${QJS_DIR}/libunicode.c
    ${QJS_DIR}/quickjs.c
)

target_include_directories(xunzaoterm PRIVATE
    ${NATIVERENDER_ROOT_PATH}
    ${PKPY_DIR}
    ${QJS_DIR}
)

target_compile_definitions(xunzaoterm PRIVATE
    PK_ENABLE_THREADS=0
    PK_ENABLE_OS=1
    _GNU_SOURCE
    "CONFIG_VERSION=\"xunzao-quickjs\""
)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)

target_compile_options(xunzaoterm PRIVATE
    -Wno-unused-parameter
    -Wno-unused-variable
    -Wno-sign-compare
    -Wno-missing-field-initializers
)

target_link_libraries(xunzaoterm PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    z
    m
)
