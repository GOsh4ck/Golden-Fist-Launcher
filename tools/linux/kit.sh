#!/bin/bash
# Builds the kit the AppImage carries: what builds the game program on the player's PC (launcher/builder), with its own
# compiler (tools/linux/toolchain.sh) and the game's libraries in it, so that the PC needs neither. Only glibc (2.36 or
# newer) and the Vulkan loader with its driver stay the system's.
#
#   BUILD/launcher/kit/            the kit (launcher/builder/CMakeLists.txt says what is in it)
#   BUILD/launcher/kit/toolchain/  the compiler
#   BUILD/launcher/kit/NOTICE      where each piece comes from, its license, and the license texts
#
# usage: tools/linux/kit.sh DEPS TOOLCHAIN BUILD
#   DEPS       folder for the downloads and the libraries' builds (toolchain.sh's will do)
#   TOOLCHAIN  toolchain.sh's OUT, for this PC's processor
#   BUILD      a build folder of its own
# Needs CMake, Ninja, Python 3, Perl, make, pkg-config, wayland-scanner, curl, binutils; MinGW-w64's GCC for the kit's
# Windows helpers; on ARM64 also Clang and LLD (the importer's x86-64 helper). First, once per checkout:
#   python3 tools/setup_deps.py --launcher --windows
# Environment: JOBS (default: all processors).
set -euo pipefail

if [ $# -ne 3 ] || [ "${1:-}" = --help ]; then
    sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
    exit 2
fi
repo=$(cd "$(dirname "$0")/../.." && pwd)
deps=$(mkdir -p "$1" && cd "$1" && pwd)
toolchain=$(cd "$2" && pwd)
build=$(mkdir -p "$3" && cd "$3" && pwd)
arch=$(uname -m)
jobs=${JOBS:-$(nproc)}
case $arch in
    x86_64) openssl_target=linux-x86_64 ;;
    aarch64) openssl_target=linux-aarch64 ;;
    *) echo "error: the kit is made on x86-64 or ARM64, not on $arch" >&2; exit 1 ;;
esac
"$toolchain/bin/clang" --version >/dev/null || { echo "error: $toolchain has no compiler for this PC" >&2; exit 1; }
for source in ZArchive addrlib SDL shaderc/third_party/spirv-tools Vulkan-Headers; do
    [ -f "$repo/third_party/$source/CMakeLists.txt" ] || [ -d "$repo/third_party/$source/src" ] ||
        { echo "error: third_party/$source is missing: python3 tools/setup_deps.py --launcher --windows" >&2; exit 1; }
done
for tool in cmake ninja python3 perl make pkg-config wayland-scanner curl readelf nm; do
    command -v "$tool" >/dev/null || { echo "error: $tool is not installed" >&2; exit 1; }
done

sysroot=$deps/sysroot-$arch
python3 "$repo/tools/linux/debian.py" fetch "$arch" "$deps/download/debian" "$sysroot" c desktop vulkan >&2
debian=$arch-linux-gnu

# The libraries, built once for each compiler (its script and version), set of pins and this script down to where they
# are made.
key=$({ sed '/^echo "== the kit"/q' "$0"; cat "$repo/tools/linux/debian.lock.json" "$repo/dependencies.launcher.lock.json" \
    "$repo/dependencies.windows.lock.json" "$repo/tools/linux/toolchain.sh" "$toolchain/VERSION"; } | sha256sum | cut -c1-12)
prefix=$deps/libraries-$arch-$key
work=$deps/libraries-build-$arch
mkdir -p "$prefix/licenses" "$work"
maps="-ffile-prefix-map=$repo/= -ffile-prefix-map=$deps/= -ffile-prefix-map=$build/="
cmake_kit=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$repo/cmake/toolchain-linux-kit.cmake"
    -DTTT2_KIT_TOOLCHAIN="$toolchain" -DTTT2_KIT_SYSROOT="$sysroot" -DTTT2_KIT_PREFIX="$prefix"
    -DCMAKE_C_FLAGS="$maps" -DCMAKE_CXX_FLAGS="$maps")
library=(-DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF)
# (pkg-config, which SDL and FindOpenSSL ask, sees Debian's and ours only)
export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig:$sysroot/usr/lib/$debian/pkgconfig:$sysroot/usr/share/pkgconfig
export PKG_CONFIG_PATH= PKG_CONFIG_SYSROOT_DIR=$sysroot

# name, version, URL, SHA-256 (the upstream release archives; the versions of CMakeLists.txt's and tools/android's)
sources=(
    "zlib 1.3.1 https://zlib.net/fossils/zlib-1.3.1.tar.gz 9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23"
    "zstd 1.5.7 https://github.com/facebook/zstd/archive/refs/tags/v1.5.7.tar.gz 37d7284556b20954e56e1ca85b80226768902e2edabd3b649e9e72c0c9012ee3"
    "openssl 3.5.10 https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03"
)
license() { cp "$1" "$prefix/licenses/$2.txt"; } # FILE NAME: for the NOTICE, which is made without the sources too
fetch() { # NAME: its source folder, downloaded and unpacked once, into $fetched
    local entry name version url sha archive
    for entry in "${sources[@]}"; do
        read -r name version url sha <<<"$entry"
        [ "$name" = "$1" ] || continue
        fetched=$deps/source/$name-$version
        [ ! -f "$fetched/.unpacked" ] || return 0
        archive=$deps/download/$name-$version.tar.gz
        mkdir -p "$deps/download"
        if [ ! -f "$archive" ] || ! echo "$sha  $archive" | sha256sum -c --status; then
            curl -fL --retry 3 -o "$archive.part" "$url" >&2 || { rm -f "$archive.part"; echo "error: downloading $url failed" >&2; exit 1; }
            echo "$sha  $archive.part" | sha256sum -c --status ||
                { echo "error: $archive.part is not the pinned $name $version ($sha)" >&2; exit 1; }
            mv "$archive.part" "$archive"
        fi
        rm -rf "$fetched" && mkdir -p "$fetched"
        tar -xf "$archive" -C "$fetched" --strip-components=1
        touch "$fetched/.unpacked"
        return 0
    done
    echo "error: no source '$1'" >&2
    exit 1
}
build_library() { # NAME SOURCE OPTION...
    local name=$1 source=$2
    shift 2
    echo "== $name" >&2
    rm -rf "${work:?}/$name"
    cmake -S "$source" -B "$work/$name" "${cmake_kit[@]}" "${library[@]}" "$@" >"$work/$name.log" 2>&1 ||
        { tail -40 "$work/$name.log" >&2; echo "error: $name cannot be configured" >&2; exit 1; }
    cmake --build "$work/$name" -j "$jobs" >>"$work/$name.log" 2>&1 ||
        { tail -40 "$work/$name.log" >&2; echo "error: $name does not build" >&2; exit 1; }
    cmake --install "$work/$name" >>"$work/$name.log"
}

if [ ! -f "$prefix/lib/libz.a" ]; then
    fetch zlib
    license "$fetched/LICENSE" zlib
    build_library zlib "$fetched" -DZLIB_BUILD_EXAMPLES=OFF
    rm -f "$prefix"/lib/libz.so* # (zlib builds both)
fi
if [ ! -f "$prefix/lib/libzstd.a" ]; then
    fetch zstd
    license "$fetched/LICENSE" zstd
    build_library zstd "$fetched/build/cmake" -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_TESTS=OFF \
        -DZSTD_BUILD_SHARED=OFF -DZSTD_BUILD_STATIC=ON
fi
if [ ! -f "$prefix/lib/libcrypto.a" ]; then
    echo "== openssl" >&2
    fetch openssl
    license "$fetched/LICENSE.txt" openssl
    rm -rf "$work/openssl" && mkdir -p "$work/openssl"
    (
        cd "$work/openssl"
        # (its folder for configuration and certificates, which it is never asked for, named as the system's)
        "$fetched/Configure" "$openssl_target" --prefix="$prefix" --libdir=lib --openssldir=/etc/ssl no-shared no-tests \
            no-apps no-docs no-module no-dso no-engine CC="$toolchain/bin/clang" AR="$(command -v llvm-ar || command -v ar)" \
            RANLIB="$(command -v llvm-ranlib || command -v ranlib)" CFLAGS="-O2 -fPIC --sysroot=$sysroot $maps"
        # (what it says of how it was made, and the folders it names, without this PC's)
        folders=(ENGINESDIR=/usr/lib/engines-3 MODULESDIR=/usr/lib/ossl-modules)
        make crypto/buildinf.h CC=clang LIB_CFLAGS=-O2 CPPFLAGS_Q=
        make -j "$jobs" build_libs "${folders[@]}"
        make install_dev "${folders[@]}"
    ) >"$work/openssl.log" 2>&1 || { tail -40 "$work/openssl.log" >&2; echo "error: OpenSSL does not build" >&2; exit 1; }
fi
if [ ! -f "$prefix/lib/libSDL3.a" ]; then
    # The launcher's SDL and its choices (cmake/LauncherSDL.cmake), and its check of what it was built with; and libusb,
    # opened when it is there, without which SDL has neither the GameCube adapter nor the Switch 2 controllers.
    build_library SDL "$repo/third_party/SDL" -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF \
        -DSDL_EXAMPLES=OFF -DSDL_INSTALL=ON -DSDL_INSTALL_DOCS=OFF -DSDL_INSTALL_CPACK=OFF -DSDL_UNINSTALL=OFF \
        -DSDL_GPU=OFF -DSDL_CAMERA=OFF -DSDL_RENDER_GPU=OFF -DSDL_DEPS_SHARED=ON -DSDL_X11=ON -DSDL_X11_SHARED=ON \
        -DSDL_WAYLAND=ON -DSDL_WAYLAND_SHARED=ON -DSDL_WAYLAND_LIBDECOR=ON -DSDL_WAYLAND_LIBDECOR_SHARED=ON \
        -DSDL_KMSDRM=OFF -DSDL_PIPEWIRE=ON -DSDL_PIPEWIRE_SHARED=ON -DSDL_PULSEAUDIO=ON -DSDL_PULSEAUDIO_SHARED=ON \
        -DSDL_ALSA=ON -DSDL_ALSA_SHARED=ON -DSDL_JACK=OFF -DSDL_SNDIO=OFF -DSDL_OSS=OFF -DSDL_LIBUDEV=ON -DSDL_DBUS=ON \
        -DSDL_IBUS=ON -DSDL_LIBURING=OFF -DSDL_HIDAPI=ON -DSDL_HIDAPI_LIBUSB=ON -DSDL_HIDAPI_LIBUSB_SHARED=ON -DSDL_VULKAN=ON -DSDL_AVX512F=OFF \
        -DSDL_CCACHE=OFF -DSDL_RPATH=OFF
    cmake -DCONFIG="$work/SDL/include-config-release/build_config/SDL_build_config.h" -DSYSTEM=Linux \
        -P "$repo/cmake/LauncherSDLCheck.cmake" >&2 &&
        grep -q '^#define SDL_LIBUSB_DYNAMIC "libusb-1.0.so.0"' "$work/SDL/include-config-release/build_config/SDL_build_config.h" ||
        { rm -f "$prefix/lib/libSDL3.a"; echo "error: SDL was built without something it needs" >&2; exit 1; }
fi
if [ ! -f "$prefix/lib/libshaderc_combined.a" ]; then
    # (as Set Up Game on Windows builds it: tools/setup_windows_runtime.ps1)
    build_library shaderc "$repo/third_party/shaderc" -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON \
        -DSHADERC_SKIP_EXECUTABLES=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON -DSHADERC_ENABLE_WERROR_COMPILE=OFF \
        -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON -DENABLE_GLSLANG_BINARIES=OFF
    [ -f "$prefix/lib/libshaderc_combined.a" ] || cp "$work/shaderc/libshaderc/libshaderc_combined.a" "$prefix/lib/"
fi

echo "== the kit" >&2
# (--fresh: CMake would keep where it found the libraries before)
cmake --fresh -S "$repo" -B "$build" "${cmake_kit[@]}" -DTTT2_LINUX_KIT=ON -DTTT2_GENERATED_DIR= \
    -DOPENSSL_ROOT_DIR="$prefix" -DOPENSSL_USE_STATIC_LIBS=ON -DSDL3_DIR="$prefix/lib/cmake/SDL3" \
    -DZLIB_INCLUDE_DIR="$prefix/include" -DZLIB_LIBRARY="$prefix/lib/libz.a" \
    -DVulkan_INCLUDE_DIR="$repo/third_party/Vulkan-Headers/include" \
    -DVulkan_LIBRARY="$sysroot/usr/lib/$debian/libvulkan.so.1" -DSHADERC_LIBRARY="$prefix/lib/libshaderc_combined.a" \
    -DTTT2_SHADERC_INCLUDE_DIR="$prefix/include"
cmake --build "$build" -j "$jobs" --target ttt2_kit
kit=$build/launcher/kit

# What the kit's programs and the game program it links (kit_check) need of the system: glibc no newer than Debian
# 12's, and the Vulkan loader; nothing of this system's.
. "$repo/launcher/appimage/release_checks.sh"
release_glibc=GLIBC_2.36
system=(libc.so.6 libm.so.6 "$release_loader")
for program in "$kit/bin/ttt2-build" "$kit/bin/cafe-recomp" "$kit/toolchain/bin/llvm"; do
    release_check_versions "$program"
    release_check_libraries "$program" "${system[@]}"
done
release_check_versions "$build/launcher/builder/kit_check"
release_check_libraries "$build/launcher/builder/kit_check" "${system[@]}" libvulkan.so.1
if [ "$arch" = aarch64 ]; then
    release_check_alignment "$kit/bin" "$kit/toolchain/bin/llvm" "$build/launcher/builder/kit_check"
else
    release_check_isa_level "$kit/bin" "$kit/toolchain/bin/llvm" "$build/launcher/builder/kit_check"
fi

# NOTICE: every archive must be one it names.
for archive in "$kit"/lib/*.a; do
    case $(basename "$archive") in
        libttt2_*.a | libcafe_*.a | libzarchive.a | libamd_addrlib.a | libSDL3.a | libcrypto.a | libzstd.a | libz.a | \
            libshaderc_combined.a) ;;
        *) die "the kit holds $(basename "$archive"), which its NOTICE does not name: add it" ;;
    esac
done
version_of() { # PACKAGE: Debian's version of it
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["packages"][sys.argv[2]][sys.argv[3]]["version"])' \
        "$repo/tools/linux/debian.lock.json" "$arch" "$1"
}
snapshot=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["snapshot"])' "$repo/tools/linux/debian.lock.json")
section() { # TITLE FILE
    printf '\n================================================================================\n%s\n' "$1"
    printf '================================================================================\n'
    cat "$2"
}
{
    cat <<EOF
The kit with which Golden Fist Launcher builds the game on this PC holds these pieces of other projects, unchanged but
that the compiler is without its debug information and AMD's FidelityFX SDK has this project's changes.

The compiler (toolchain/)
toolchain/bin/llvm: Clang and LLD; toolchain/lib/clang/: its own headers and runtime (compiler-rt);
toolchain/include/, toolchain/lib/*/: LLVM's C++ library (libc++, libc++abi, libunwind)
  Built from LLVM's release source ($(cat "$toolchain/VERSION"): tools/linux/toolchain.sh names the archive and its
  SHA-256). License: Apache License 2.0 with LLVM Exceptions.
toolchain/sysroot/: the GNU C Library's headers, start files and libraries, to link with (the program then uses the
system's own)
  Debian's packages libc6 and libc6-dev $(version_of libc6). License: GNU Lesser General Public License 2.1 or later,
  parts under others; the start files and libc_nonshared.a may be linked into any program (their exceptions). Source:
  https://snapshot.debian.org/archive/debian/$snapshot/pool/main/g/glibc/
  (glibc_2.36.orig.tar.xz and glibc_$(version_of libc6).debian.tar.xz)
toolchain/sysroot/usr/include/{linux,asm-generic}, .../asm: the Linux kernel's headers for programs
  Debian's package linux-libc-dev $(version_of linux-libc-dev). License: GPL 2 with the Linux-syscall-note, which says
  that programs that use these headers are not covered by it. Source: https://snapshot.debian.org/archive/debian/$snapshot/pool/main/l/linux/

The game's libraries (lib/: the game is linked with them)
libttt2_*.a, libcafe_*.a, generated_stub.o, include/cafe/, bin/
  This project's own. License: MIT. In them also AMD's FidelityFX SDK (FSR 3.1, MIT) and Snapdragon Game Super
  Resolution 1's shader (BSD 3-Clause).
libSDL3.a: SDL $(sed -n 's/^Version: //p' "$prefix/lib/pkgconfig/sdl3.pc") (zlib license; parts others wrote for it under their own)
libcrypto.a: OpenSSL $(sed -n 's/^ *"openssl \([0-9.]*\) .*/\1/p' "$0") (Apache License 2.0)
libzstd.a: zstd $(sed -n 's/^ *"zstd \([0-9.]*\) .*/\1/p' "$0") (used under its BSD license)
libz.a: zlib $(sed -n 's/^ *"zlib \([0-9.]*\) .*/\1/p' "$0") (zlib license)
libzarchive.a: ZArchive (MIT-0; its sha_256.c: Unlicense or 0BSD)
libamd_addrlib.a: AMD's address library (MIT)
libshaderc_combined.a: shaderc $(sed -n 's/^Version: //p' "$prefix/lib/pkgconfig/shaderc.pc") and SPIRV-Tools (Apache License 2.0), SPIRV-Headers (MIT-style) and glslang (BSD 3-Clause
  and the others its LICENSE.txt lists; its parser made by GNU Bison: GPL 3 with the Bison exception, which lets any
  program carry it)
libvulkan.so: the Vulkan loader, to link with (the program then uses the system's own)
  Debian's package libvulkan1 $(version_of libvulkan1). License: Apache License 2.0.
EOF
    section "LLVM: Apache License 2.0 with LLVM Exceptions" "$toolchain/licenses/LLVM.txt"
    section "The GNU C Library" "$toolchain/licenses/glibc.txt"
    section "GNU Lesser General Public License 2.1" "$repo/licenses/appimage-runtime/libfuse-LGPL2.txt"
    section "The Linux kernel's headers (Debian's copyright file)" "$toolchain/licenses/linux-headers.txt"
    section "Linux-syscall-note" "$repo/tools/linux/licenses/Linux-syscall-note.txt"
    section "GNU General Public License 2" "$repo/tools/linux/licenses/GPL-2.0.txt"
    section "This project (LICENSE)" "$repo/LICENSE"
    section "FidelityFX SDK" "$repo/licenses/FidelityFX-SDK.txt"
    section "Snapdragon Game Super Resolution" "$repo/licenses/Snapdragon-GSR.txt"
    section "SDL" "$repo/licenses/SDL/LICENSE.txt"
    section "SDL's HIDAPI" "$repo/licenses/SDL/hidapi.txt"
    section "SDL's yuv2rgb" "$repo/licenses/SDL/yuv2rgb.txt"
    section "SDL's stb_image" "$repo/licenses/stb.txt"
    for part in imKStoUCS edid xsettings-client xdg-user-dirs wayland-protocols; do
        section "SDL's $part" "$repo/licenses/SDL/$part.txt"
    done
    section "OpenSSL" "$prefix/licenses/openssl.txt"
    section "zstd" "$prefix/licenses/zstd.txt"
    section "zlib" "$prefix/licenses/zlib.txt"
    section "ZArchive" "$repo/licenses/ZArchive.txt"
    section "AMD's address library" "$repo/licenses/addrlib.txt"
    section "shaderc" "$repo/third_party/shaderc/LICENSE"
    section "SPIRV-Tools" "$repo/third_party/shaderc/third_party/spirv-tools/LICENSE"
    section "SPIRV-Headers" "$repo/third_party/shaderc/third_party/spirv-headers/LICENSE"
    section "glslang" "$repo/third_party/shaderc/third_party/glslang/LICENSE.txt"
    section "The Vulkan loader" "$sysroot/usr/share/doc/libvulkan1/copyright"
} >"$kit/NOTICE"

# Nothing in it says where it was made.
named=$(grep -rlF -e "$repo/" -e "$deps/" -e "$build/" "$kit" || true)
[ -z "$named" ] || die "these name folders of this PC: $named"

# The kit works, and only with what it brings: the check a build begins with, without any compiler of this PC's.
env -i HOME="$build" PATH=/usr/bin:/bin "$kit/bin/ttt2-build" check --work "$build/check" >"$build/check.log" 2>&1 &&
    grep -q '^@ok' "$build/check.log" && grep -qF "($kit/toolchain/bin/clang++)" "$build/check.log" ||
    { cat "$build/check.log" >&2; die "the kit's own check fails"; }
echo "== $kit ($(du -sh "$kit" | cut -f1))" >&2
