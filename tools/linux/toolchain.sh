#!/bin/bash
# Builds the compiler the AppImage carries, with which the player's PC builds the game program without one of its own
# (SteamOS and other image-based systems have none): Clang and LLD as one program, LLVM's C++ library, and glibc's
# development files. The phone's (tools/android/toolchain.sh) is the same LLVM.
#
# It is a folder that works wherever it is put, with nothing of the system but glibc 2.36 or newer:
#   OUT/bin/                llvm (Clang and LLD in one), clang, clang++ and ld.lld (scripts that start it as these)
#   OUT/lib/clang/21/       the compiler's own headers and runtime (compiler-rt's builtins and start files)
#   OUT/include, OUT/lib/   LLVM's C++ library, static (libc++ with libc++abi, libunwind), hidden from other libraries:
#                           the graphics driver in the same process has its own (libstdc++)
#   OUT/sysroot/            glibc's headers, start files and libraries to link with, and the kernel's headers those use
#   OUT/VERSION, licenses/  "Clang 21.1.8", and the pieces' license texts
# The programs it makes need glibc 2.36 or newer (Debian 12's: tools/linux/debian.py), whatever system makes them.
#
# usage: tools/linux/toolchain.sh ARCH DEPS OUT
#        tools/linux/toolchain.sh --key          what the programs are built from, as one word (for GitHub's cache)
#   ARCH   x86_64 or aarch64
#   DEPS   folder for the downloads and the builds (about 6 GB for each processor). What takes hours is kept in
#          DEPS/llvm-made-ARCH and built again only when --key changes; that folder alone is enough for the rest.
#   OUT    the compiler's folder (made anew)
# Clang is built twice: first with counters in it, which watch it compile code like the game program's (training.py), then
# for good, optimised for what it was seen doing (PGO) and as one whole (ThinLTO). It compiles the game in about two thirds
# of the time for it, and makes the same programs. (For another processor than this PC's it is built once, without PGO.)
# Needs CMake, Ninja, Python 3, Clang and LLD 19 or newer with compiler-rt (for another processor than this PC's too), curl.
# Environment: JOBS (default: all processors), LINK_JOBS (default 1: linking Clang takes gigabytes).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# (this script from the line "built here" to "put together here", what its Clang is trained with, LLVM's pin and glibc's)
key=$({
    sed -n '/^# == built here/,/^# == put together here/p' "$here/toolchain.sh"
    cat "$here/training.py"
    grep -E '^llvm_(version|sha)=' "$here/../android/toolchain.sh"
    grep -E -A5 '"(libc6|libc6-dev|linux-libc-dev)": ' "$here/debian.lock.json"
} | sha256sum | cut -c1-16)
if [ "${1:-}" = --key ]; then
    echo "$key"
    exit
fi
if [ $# -ne 3 ] || [ "${1:-}" = --help ]; then
    sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
    exit 2
fi
arch=$1
deps=$(mkdir -p "$2" && cd "$2" && pwd)
out=$(mkdir -p "$3" && cd "$3" && pwd)
case $arch in
    x86_64) target=X86 loader=ld-linux-x86-64.so.2 ;;
    aarch64) target=AArch64 loader=ld-linux-aarch64.so.1 ;;
    *) echo "unknown processor '$arch' (x86_64 or aarch64)" >&2; exit 1 ;;
esac
triple=$arch-unknown-linux-gnu
debian=$arch-linux-gnu # (Debian's folders)
jobs=${JOBS:-$(nproc)}
link_jobs=${LINK_JOBS:-1}

# The phone's LLVM, its version and archive pinned there.
android=$here/../android/toolchain.sh
llvm_version=$(sed -n 's/^llvm_version=//p' "$android")
llvm_sha=$(sed -n 's/^llvm_sha=//p' "$android")
llvm_url=https://github.com/llvm/llvm-project/releases/download/llvmorg-$llvm_version/llvm-project-$llvm_version.src.tar.xz
major=${llvm_version%%.*}
source=$deps/source/llvm-project-$llvm_version.src
sysroot=$deps/sysroot-c-$arch
made=$deps/llvm-made-$arch
python3 "$here/debian.py" fetch "$arch" "$deps/download/debian" "$sysroot" c >&2

if [ "$(cat "$made/.key" 2>/dev/null)" != "$key" ]; then
# == built here
for tool in cmake ninja clang clang++ ld.lld llvm-ar llvm-ranlib llvm-strip llvm-profdata curl; do
    command -v "$tool" >/dev/null || { echo "error: $tool is not installed" >&2; exit 1; }
done
if [ ! -f "$source/.unpacked" ]; then
    archive=$deps/download/llvm-project-$llvm_version.src.tar.xz
    mkdir -p "$deps/download" "$deps/source"
    if [ ! -f "$archive" ] || ! echo "$llvm_sha  $archive" | sha256sum -c --status; then
        echo "== downloading LLVM $llvm_version" >&2
        curl -fL --retry 3 -o "$archive.part" "$llvm_url" >&2 ||
            { rm -f "$archive.part"; echo "error: downloading $llvm_url failed" >&2; exit 1; }
        echo "$llvm_sha  $archive.part" | sha256sum -c --status ||
            { echo "error: $archive.part is not the pinned LLVM $llvm_version ($llvm_sha)" >&2; exit 1; }
        mv "$archive.part" "$archive"
    fi
    rm -rf "$source"
    tar -xf "$archive" -C "$deps/source"
    touch "$source/.unpacked"
fi

build=$deps/llvm-$arch
prefix=$build/prefix

# This PC's Clang makes everything here, against that glibc and, once it is built, our own runtime: its headers with
# our libraries in one resource folder.
resource=$build/resource
mkdir -p "$resource/lib/$triple"
ln -sfn "$(clang -print-resource-dir)/include" "$resource/include"
base="--target=$triple --sysroot=$sysroot -resource-dir=$resource"
common=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=$arch
    -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_ASM_COMPILER=clang
    -DCMAKE_C_COMPILER_TARGET=$triple -DCMAKE_CXX_COMPILER_TARGET=$triple -DCMAKE_ASM_COMPILER_TARGET=$triple
    -DCMAKE_AR="$(command -v llvm-ar)" -DCMAKE_RANLIB="$(command -v llvm-ranlib)"
    -DCMAKE_SYSROOT="$sysroot" -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
    # (no path of this PC in what a program may say)
    -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON)
maps="-ffile-prefix-map=$source/= -ffile-prefix-map=$build/="

if [ ! -f "$build/.runtime" ]; then
    echo "== compiler-rt's builtins for $arch" >&2
    cmake -S "$source/compiler-rt/lib/builtins" -B "$build/builtins" "${common[@]}" \
        -DCMAKE_C_FLAGS="$base $maps" -DCMAKE_ASM_FLAGS="$base" -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON -DCOMPILER_RT_BUILD_CRT=ON \
        -DCMAKE_INSTALL_PREFIX="$prefix/lib/clang/$major" >/dev/null
    cmake --build "$build/builtins" -j "$jobs"
    cmake --install "$build/builtins" >/dev/null
    cp -a "$prefix/lib/clang/$major/lib/$triple/." "$resource/lib/$triple/"

    echo "== LLVM's C++ library for $arch" >&2
    cmake -S "$source/runtimes" -B "$build/runtimes" "${common[@]}" \
        -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" -DLLVM_DEFAULT_TARGET_TRIPLE=$triple \
        -DCMAKE_C_FLAGS="$base $maps" -DCMAKE_CXX_FLAGS="$base $maps" -DCMAKE_ASM_FLAGS="$base" \
        -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld -rtlib=compiler-rt -unwindlib=none" \
        -DCMAKE_INSTALL_PREFIX="$prefix" -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLIBUNWIND_ENABLE_SHARED=OFF -DLIBUNWIND_USE_COMPILER_RT=ON -DLIBUNWIND_HIDE_SYMBOLS=ON \
        -DLIBUNWIND_INCLUDE_TESTS=OFF -DLIBUNWIND_INSTALL_HEADERS=ON \
        -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
        -DLIBCXXABI_HERMETIC_STATIC_LIBRARY=ON -DLIBCXXABI_INCLUDE_TESTS=OFF \
        -DLIBCXX_ENABLE_SHARED=OFF -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_CXX_ABI=libcxxabi \
        -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON -DLIBCXX_HERMETIC_STATIC_LIBRARY=ON -DLIBCXX_INCLUDE_TESTS=OFF \
        -DLIBCXX_INCLUDE_BENCHMARKS=OFF -DLIBCXX_INSTALL_MODULES=OFF >/dev/null
    cmake --build "$build/runtimes" -j "$jobs"
    cmake --install "$build/runtimes" >/dev/null
    touch "$build/.runtime"
fi

# Clang and LLD themselves, with that C++ library. By default they use what lies beside them: the C++ library, the
# runtime, LLD and the sysroot (found from the program's own folder).
native=()
if [ "$arch" != "$(uname -m)" ]; then
    # (LLVM's table generators run on this PC while it is built)
    host=$deps/llvm-host
    if [ ! -x "$host/bin/clang-tblgen" ] || [ ! -x "$host/bin/llvm-tblgen" ] || [ ! -x "$host/bin/llvm-min-tblgen" ]; then
        cmake -S "$source/llvm" -B "$host" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang \
            -DCMAKE_CXX_COMPILER=clang++ -DLLVM_ENABLE_PROJECTS=clang -DLLVM_TARGETS_TO_BUILD="AArch64;X86" \
            -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
            -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF >/dev/null
        cmake --build "$host" -j "$jobs" --target llvm-tblgen llvm-min-tblgen clang-tblgen
    fi
    native=(-DLLVM_NATIVE_TOOL_DIR="$host/bin")
fi
cxx="-nostdinc++ -isystem $prefix/include/$triple/c++/v1 -isystem $prefix/include/c++/v1"
link="-fuse-ld=lld -rtlib=compiler-rt -unwindlib=none -nostdlib++ -L$prefix/lib/$triple -Wl,--exclude-libs,ALL"
build_clang() { # FOLDER, and more settings for CMake
    local folder=$1
    shift
    cmake -S "$source/llvm" -B "$folder" "${common[@]}" "${native[@]}" \
        -DCMAKE_C_FLAGS="$base $maps" -DCMAKE_CXX_FLAGS="$base $maps $cxx" -DCMAKE_ASM_FLAGS="$base" \
        -DCMAKE_EXE_LINKER_FLAGS="$link" -DCMAKE_SHARED_LINKER_FLAGS="$link" -DCMAKE_MODULE_LINKER_FLAGS="$link" \
        -DCMAKE_CXX_STANDARD_LIBRARIES="-l:libc++.a -l:libunwind.a -lpthread -ldl -lm" \
        -DLLVM_HOST_TRIPLE=$triple -DLLVM_DEFAULT_TARGET_TRIPLE=$triple \
        -DLLVM_ENABLE_PROJECTS="clang;lld" -DLLVM_TARGETS_TO_BUILD=$target \
        -DLLVM_TOOL_LLVM_DRIVER_BUILD=ON -DLLVM_DISTRIBUTION_COMPONENTS="clang;lld;llvm-driver" \
        -DLLVM_PARALLEL_LINK_JOBS="$link_jobs" \
        -DCLANG_DEFAULT_CXX_STDLIB=libc++ -DCLANG_DEFAULT_RTLIB=compiler-rt -DCLANG_DEFAULT_UNWINDLIB=libunwind \
        -DCLANG_DEFAULT_LINKER=lld -DDEFAULT_SYSROOT=../sysroot -DCLANG_DEFAULT_PIE_ON_LINUX=ON \
        -DCLANG_CONFIG_FILE_SYSTEM_DIR= -DCLANG_CONFIG_FILE_USER_DIR= \
        -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
        -DLLVM_ENABLE_LIBPFM=OFF -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_HTTPLIB=OFF -DLLVM_ENABLE_PLUGINS=OFF \
        -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_TERMINFO=OFF \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLLVM_BUILD_UTILS=OFF -DCLANG_PLUGIN_SUPPORT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
        -DCLANG_ENABLE_OBJC_REWRITER=OFF -DCLANG_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_DOCS=OFF "$@" >/dev/null
    cmake --build "$folder" -j "$jobs" --target llvm-driver clang-resource-headers
}
profile=()
if [ "$arch" = "$(uname -m)" ]; then
    counts=$build/clang-$key.profdata
    if [ ! -f "$counts" ]; then
        echo "== Clang for $arch with counters" >&2
        counters=$(find "$(clang -print-resource-dir)/lib" \( -path "*$arch*/libclang_rt.profile.a" -o \
            -name "libclang_rt.profile-$arch.a" \) -print -quit)
        [ -n "$counters" ] || { echo "error: this PC's Clang has no libclang_rt.profile (compiler-rt)" >&2; exit 1; }
        cp -L "$counters" "$resource/lib/$triple/libclang_rt.profile.a"
        build_clang "$build/watched" -DLLVM_BUILD_INSTRUMENTED=IR -DLLVM_PROFILE_DATA_DIR="$build/counts"
        echo "== what it does with code like the game program's" >&2
        rm -rf "$build/training" "$build/counts"
        python3 "$here/training.py" "$build/training"
        case $arch in # (the game program's: TTT2_GENERATED_OPTIONS in CMakeLists.txt)
            x86_64) processor=-march=x86-64-v3 ;;
            aarch64) processor="-fsigned-char -ffp-contract=off" ;;
        esac
        # shellcheck disable=SC2086
        (cd "$build/training" && printf '%s\0' *.cpp | xargs -0 -P "$jobs" -I{} "$build/watched/bin/llvm" clang++ --sysroot="$sysroot" \
            $cxx -std=gnu++20 -O2 $processor -fno-exceptions -Wno-unused-label -fPIE -I"$here/../../runtime/include" -c {} -o {}.o)
        "$build/watched/bin/llvm" ld.lld -shared -o "$build/training/all.so" "$build/training/"*.o
        llvm-profdata merge -o "$counts.part" "$build/counts/"*.profraw
        mv "$counts.part" "$counts"
        rm -rf "$build/watched" "$build/training" "$build/counts"
    fi
    profile=(-DLLVM_PROFDATA_FILE="$counts")
fi
echo "== Clang and LLD for $arch" >&2
build_clang "$build/clang" -DLLVM_ENABLE_LTO=Thin "${profile[@]}"

rm -rf "$made"
mkdir -p "$made/bin" "$made/lib/clang/$major" "$made/lib/$triple"
llvm-strip --strip-all -o "$made/bin/llvm" "$build/clang/bin/llvm"
cp -aL "$build/clang/lib/clang/$major/include" "$made/lib/clang/$major/include"
cp -a "$prefix/lib/clang/$major/lib" "$made/lib/clang/$major/lib"
cp -a "$prefix/include" "$made/include"
cp "$prefix/lib/$triple/"{libc++.a,libc++abi.a,libunwind.a} "$made/lib/$triple/"
cp "$source/llvm/LICENSE.TXT" "$made/LICENSE.TXT"
echo "$key" >"$made/.key"
# == put together here
fi

echo "== $out" >&2
rm -rf "$out"
mkdir -p "$out/sysroot/usr/lib/$debian" "$out/licenses"
cp -a "$made/bin" "$made/lib" "$made/include" "$out/"
# (The program must be called llvm: under another name it takes "clang", with which it starts itself, for a file.
# Scripts and no links, here and below: the .tar.gz may be unpacked on a drive that has none, exFAT.)
for name in clang clang++ ld.lld; do
    printf '#!/bin/sh\nexec "${0%%/*}/llvm" %s "$@"\n' "$name" >"$out/bin/$name"
    chmod 755 "$out/bin/$name"
done

# glibc: every header, its start files, and the libraries a program links with (those that glibc 2.34 took into
# libc.so.6 are there, empty, for -lpthread and the like).
cp -a "$sysroot/usr/include" "$out/sysroot/usr/"
lib=$sysroot/usr/lib/$debian
for file in crt1.o Scrt1.o crti.o crtn.o libc.so libc.so.6 libc_nonshared.a libm.so libm.so.6 libmvec.so.1 libpthread.a \
    libdl.a librt.a libutil.a "$loader"; do
    [ -e "$lib/$file" ] || { [ "$file" = libmvec.so.1 ] && continue; [ "$file" = "$loader" ] && continue; echo "error: glibc has no $file" >&2; exit 1; }
    cp -L "$lib/$file" "$out/sysroot/usr/lib/$debian/"
done
for folder in lib64 lib; do # (the loader's: /lib64 on x86-64, /lib on ARM64)
    [ -e "$out/sysroot/usr/lib/$debian/$loader" ] || [ ! -e "$sysroot/$folder/$loader" ] ||
        cp -L "$sysroot/$folder/$loader" "$out/sysroot/usr/lib/$debian/$loader"
done
# (libc.so and libm.so are linker scripts: the files they name, where they are here)
for script in libc.so libm.so; do
    if head -c 200 "$out/sysroot/usr/lib/$debian/$script" | grep -q 'GNU ld script'; then
        sed -i "s# /lib/$debian/# /usr/lib/$debian/#g; s# /lib\(64\)\{0,1\}/$loader# /usr/lib/$debian/$loader#g" \
            "$out/sysroot/usr/lib/$debian/$script"
    fi
done
[ -z "$(find "$out" -type l)" ] || { echo "error: links in $out: $(find "$out" -type l | head -3)" >&2; exit 1; }
# The kernel's headers: those glibc's name, and what those name in turn.
rm -rf "$out/sysroot/usr/include/"{linux,asm-generic,drm,misc,mtd,rdma,scsi,sound,video,xen} "$out/sysroot/usr/include/$debian/asm"
while :; do
    added=0
    for name in $(grep -rhoE '#[[:space:]]*include[[:space:]]*<(linux|asm|asm-generic)/[^>]*>' "$out/sysroot/usr/include" |
        sed 's/.*<\(.*\)>/\1/' | sort -u); do
        for folder in usr/include "usr/include/$debian"; do
            if [ -f "$sysroot/$folder/$name" ] && [ ! -f "$out/sysroot/$folder/$name" ]; then
                mkdir -p "$(dirname "$out/sysroot/$folder/$name")"
                cp "$sysroot/$folder/$name" "$out/sysroot/$folder/$name"
                added=1
            fi
        done
    done
    [ "$added" = 1 ] || break
done
echo "Clang $llvm_version" >"$out/VERSION"
# The licenses, for the kit's NOTICE (kit.sh).
cp "$made/LICENSE.TXT" "$out/licenses/LLVM.txt"
cp "$sysroot/usr/share/doc/libc6/copyright" "$out/licenses/glibc.txt"
cp "$sysroot/usr/share/doc/linux-libc-dev/copyright" "$out/licenses/linux-headers.txt"
# It works from where it is, and what it makes starts (on this PC's own kind of processor).
if [ "$arch" = "$(uname -m)" ]; then
    try=$(mktemp -d)
    trap 'rm -rf "$try"' EXIT
    cat >"$try/try.cpp" <<'EOF'
#include <cstdio>
#include <stdexcept>
#include <string>
#include <thread>
int main() {
    std::string said;
    std::thread([&] { said = "o"; }).join();
    try { throw std::runtime_error("k"); } catch (const std::exception& e) { said += e.what(); }
    std::puts(said.c_str());
}
EOF
    env -i PATH=/nonexistent TMPDIR="$try" "$out/bin/clang++" -std=c++20 -O2 "$try/try.cpp" -o "$try/try" &&
        [ "$("$try/try")" = ok ] || { echo "error: the compiler in $out does not work" >&2; exit 1; }
fi
du -sh "$out/bin/llvm" "$out/lib" "$out/include" "$out/sysroot" >&2
