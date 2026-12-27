# CMake toolchain file of the AppImage's kit (tools/linux/kit.sh): the compiler the kit carries
# (tools/linux/toolchain.sh), against Debian 12's glibc and desktop headers (tools/linux/debian.py), never this
# system's own. What it makes needs glibc 2.36 or newer, wherever it is made.
#
# TTT2_KIT_TOOLCHAIN  the compiler's folder
# TTT2_KIT_SYSROOT    Debian's files (the sets c, desktop and vulkan)
# TTT2_KIT_PREFIX     the libraries built for the kit (kit.sh)
# Only for this PC's own kind of processor: the kit's programs are run while it is made.
foreach(name TTT2_KIT_TOOLCHAIN TTT2_KIT_SYSROOT TTT2_KIT_PREFIX)
    if(NOT ${name})
        message(FATAL_ERROR "cmake/toolchain-linux-kit.cmake needs ${name}: use tools/linux/kit.sh")
    endif()
    # (CMake's trial projects read this file too.)
    list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES ${name})
endforeach()
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR ${CMAKE_HOST_SYSTEM_PROCESSOR})
set(CMAKE_C_COMPILER ${TTT2_KIT_TOOLCHAIN}/bin/clang)
set(CMAKE_CXX_COMPILER ${TTT2_KIT_TOOLCHAIN}/bin/clang++)
set(CMAKE_ASM_COMPILER ${TTT2_KIT_TOOLCHAIN}/bin/clang)
set(CMAKE_SYSROOT ${TTT2_KIT_SYSROOT})
set(CMAKE_FIND_ROOT_PATH ${TTT2_KIT_PREFIX} ${TTT2_KIT_SYSROOT})
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
