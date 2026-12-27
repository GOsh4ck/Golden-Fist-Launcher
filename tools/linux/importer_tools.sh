#!/bin/bash
# The programs the character importer needs on Linux beside the player's Steam, for a launcher that brings them along
# (the AppImage: launcher/appimage/make_appimage.sh --importer-tools): systems whose own files cannot change
# (SteamOS, Bazzite, Silverblue) often lack them, and their players cannot install them.
#
#   tools/linux/importer_tools.sh [--arch x86_64|aarch64] WORK
#
# WORK     a folder for the downloads, the build and the result (outside the repository): WORK/importer-tools-ARCH with
#            lib/python     CPython with numpy and Pillow                    -> usr/lib/ttt2/python
#            lib/tools      gamescope (its headless backend alone)           -> usr/lib/ttt2/tools
#            licenses       the license texts of all that is in them
# --arch   the processor they are for (default: this PC's). Another one's are built just the same, but not started here.
# Environment: JOBS (default: the processors).
#
# Python is a build of python-build-standalone, which runs from any folder, with the wheels the launcher would
# download (tools/characters/ttt2char/python_packages.lock.json); what the importer never uses is left out.
#
# gamescope is built here from its release, against Debian 12's C library (debian.py), so that it starts on every
# system the launcher is for. All it uses but the C and C++ runtimes and Vulkan's loader is built into it: the
# system's Vulkan driver, loaded into it, needs libraries of the same names (libwayland-client, libxcb, libdrm), and
# must get the system's own, not older ones of ours. Nothing is found by an environment variable, so what gamescope
# starts (Proton, the game) inherits none. gamescope.patch leaves out what the headless backend does not use, with
# the libraries that needs (libinput, libudev, libdecor). The system's Xwayland runs the game's window, as ever.
#
# Needs on the PC: clang, lld, llvm-strip or strip, meson, ninja, pkg-config, bison, glslang, patch, curl, tar, xz,
# Python 3, and expat's headers (for wayland-scanner, which runs during the build).
set -euo pipefail

usage() {
    sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
}
die() {
    echo "importer_tools.sh: $*" >&2
    exit 1
}

arch=$(uname -m)
while [ $# -gt 0 ]; do
    case $1 in
        --arch) [ $# -ge 2 ] || die "--arch needs x86_64 or aarch64"; arch=$2; shift 2 ;;
        --arch=*) arch=${1#*=}; shift ;;
        -h | --help) usage; exit 0 ;;
        -*) die "unknown option $1" ;;
        *) break ;;
    esac
done
[ $# -eq 1 ] || { usage >&2; exit 2; }
case $arch in x86_64 | aarch64) ;; *) die "for x86_64 or aarch64, not $arch" ;; esac
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
work=$(mkdir -p "$1" && cd "$1" && pwd -P)
case $work in *[[:space:]]*) die "the folder's path must not have spaces: $work" ;; esac
jobs=${JOBS:-$(nproc)}
for tool in clang clang++ ld.lld meson ninja pkg-config bison patch curl tar xz python3 readelf; do
    command -v "$tool" >/dev/null || die "$tool is needed (see --help)"
done
command -v glslang >/dev/null || command -v glslangValidator >/dev/null || die "glslang is needed (see --help)"
strip=$(command -v llvm-strip || command -v strip) || die "llvm-strip or strip is needed"

triple=$arch-linux-gnu
native=; [ "$arch" != "$(uname -m)" ] || native=1
downloads=$work/download
sysroot=$work/sysroot-$arch
source=$work/source
build=$work/build-$arch
out=$work/importer-tools-$arch
mkdir -p "$downloads"

# ---------------------------------------------------------------- what is downloaded

# fetch FILE SHA256 URL: into $downloads, once, and only the pinned file.
fetch() {
    local file=$downloads/$1 sha=$2 url=$3
    if [ -f "$file" ] && echo "$sha  $file" | sha256sum -c --status; then return; fi
    echo "== downloading $1" >&2
    curl -fL --retry 3 -sS -o "$file.part" "$url" || die "downloading $url failed: check the network"
    echo "$sha  $file.part" | sha256sum -c --status ||
        die "$url: wrong SHA-256 ($(sha256sum "$file.part" | cut -d' ' -f1), expected $sha)"
    mv "$file.part" "$file"
}
# unpack FILE FOLDER: a source archive, without its top folder.
unpack() {
    mkdir -p "$2"
    tar -xf "$downloads/$1" -C "$2" --strip-components=1
}

gamescope_version=3.17.4
github=https://github.com
fdo=https://gitlab.freedesktop.org
fetch gamescope-$gamescope_version.tar.gz aee568badb4f0b4f93e0bc1cda2a9d56a68874b1ac4834290d424899c01d7312 \
    $github/ValveSoftware/gamescope/archive/refs/tags/$gamescope_version.tar.gz
# Its submodules and Meson subprojects, at the commits that release names (wlroots' and libdisplay-info's are their
# releases 0.20.2 and 0.4.0). Left out: libliftoff and openvr, of backends that are not built.
fetch wlroots-0.20.2.tar.gz 80c567d2ed4efb2cfa6b077f22c7a710d9c78ba4e185a75e8694001114af0733 \
    $fdo/wlroots/wlroots/-/releases/0.20.2/downloads/wlroots-0.20.2.tar.gz
fetch libdisplay-info-0.4.0.tar.xz 43b180baa143e2035654759d84e2b2f5ee77d5fe817c423838c7fe59c0d68459 \
    $fdo/emersion/libdisplay-info/-/releases/0.4.0/downloads/libdisplay-info-0.4.0.tar.xz
fetch vkroots-20733b93.tar.gz 863ee36f80faa84d28e1f73b588f6f52d391d210267938a57f7a8fa14b9fd1ce \
    $github/Joshua-Ashton/vkroots/archive/20733b938267dcac60f6ac105dbb757f9cc8df9c.tar.gz
fetch reshade-696b14cd.tar.gz 3aa6feda7773cc8ffa8fb012fe95e6207c776101e29198d0e0d34a0c5e339f6a \
    $github/Joshua-Ashton/reshade/archive/696b14cd6006ae9ca174e6164450619ace043283.tar.gz
fetch SPIRV-Headers-d790ced7.tar.gz 90141b3f6261dba643fe546d56b4539e61fe40e307c5c3b9985ea9fa0622ac3f \
    $github/KhronosGroup/SPIRV-Headers/archive/d790ced752b5bfc06b6988baadef6eb2d16bdf96.tar.gz
fetch glm-0af55cce.tar.gz e7f187d83523f505eb38dd25d297ea6c0d4ed856d733e808f18253f5a8fa88a0 \
    $github/g-truc/glm/archive/0af55ccecd98d4e5a8d1fad7de25ba429d60e863.tar.gz
fetch stb-5736b15f.tar.gz d00921d49b06af62aa6bfb97c1b136bec661dd11dd4eecbcb0da1f6da7cedb4c \
    $github/nothings/stb/archive/5736b15f7ea0ffb08dd38af21067c314d6a3aae9.tar.gz
# What wlroots needs newer than Debian 12 has it.
fetch wayland-1.26.0.tar.xz 64176eaa46e4969903e286f8e5ef8331affc17fdf03ac9b58381d2b23162b7a3 \
    $fdo/wayland/wayland/-/releases/1.26.0/downloads/wayland-1.26.0.tar.xz
fetch wayland-protocols-1.50.tar.xz 4460c20cfcf68b994a5ee206ed15fc19ad312f16c96075186e83b0e3f4aa48a5 \
    $fdo/wayland/wayland-protocols/-/releases/1.50/downloads/wayland-protocols-1.50.tar.xz
fetch libdrm-2.4.134.tar.xz ac5e74d157830eb8bee44c6a6bf3ad49774ef0dd2a72bdad74a8f20308b52a95 \
    https://dri.freedesktop.org/libdrm/libdrm-2.4.134.tar.xz
fetch pixman-0.46.4.tar.xz a098c33924754ad43f981b740f6d576c70f9ed1006e12221b1845431ebce1239 \
    https://www.cairographics.org/releases/pixman-0.46.4.tar.xz
fetch libxkbcommon-1.13.3.tar.gz b50339154ec5351fe985cfa874cd3367e1e656b2688a1f23f3ed856fbb94d6f2 \
    $github/xkbcommon/libxkbcommon/archive/refs/tags/xkbcommon-1.13.3.tar.gz
fetch Vulkan-Headers-1.4.363.0.tar.gz 4a078be12bef21cfebc09d878b77a63cff9d68f899254a0b00d0e37ef73e7f7e \
    $github/KhronosGroup/Vulkan-Headers/archive/refs/tags/vulkan-sdk-1.4.363.0.tar.gz

python_version=3.14.11
python_release=20261215
standalone=$github/astral-sh/python-build-standalone
# fetch_python ARCH -> $python_archive: CPython for that processor (glibc 2.17 or newer).
fetch_python() {
    local sha
    case $1 in
        x86_64) sha=af8720bd1e0d71d84f3da6cbf0d8ac93fc1bc381e868f173c880a3f134bd0b19 ;;
        aarch64) sha=0d5e1d3b73331d78d11d2d8653f20fb6efb1ac2fac62845cd7fdd87dc2da2758 ;;
    esac
    python_archive=cpython-$python_version-$python_release-$1.tar.gz
    fetch "$python_archive" $sha "$standalone/releases/download/$python_release/cpython-$python_version%2B$python_release-$1-unknown-linux-gnu-install_only_stripped.tar.gz"
}
# (The license texts of the libraries in it are in its own sources only.)
fetch python-build-standalone-$python_release.tar.gz 05b0f102c23732e11ebeab2a65e5e16c378cd786eaf59c4337772ec15f023fb0 \
    $standalone/archive/refs/tags/$python_release.tar.gz

# ---------------------------------------------------------------- gamescope

echo "== unpacking" >&2
rm -rf "$source" "$build" "$out"
mkdir -p "$source" "$build" "$out/lib/tools" "$out/licenses"
python3 "$repo/tools/linux/debian.py" fetch "$arch" "$downloads/debian" "$sysroot" c gamescope >&2
libs=$sysroot/usr/lib/$triple
# Static libraries are taken where there are some; the C library's own are not (but the empty ones that stand for
# what it has taken in: librt, libpthread, libdl). Links to libraries that were not fetched go.
rm -f "$libs"/lib{c,m,m-2.36,mvec,g,resolv,nsl,anl,util,BrokenLocale,mcheck}.a
find "$libs" -maxdepth 1 -xtype l -delete
# (LuaJIT's asks for every symbol of the program to be shown to modules; a driver's libraries would find ours, too.)
sed -i 's/-Wl,-E//' "$libs/pkgconfig/luajit.pc"
unpack Vulkan-Headers-1.4.363.0.tar.gz "$source/Vulkan-Headers"
rm -rf "$sysroot/usr/include/vulkan" "$sysroot/usr/include/vk_video"
cp -r "$source/Vulkan-Headers/include/vulkan" "$source/Vulkan-Headers/include/vk_video" "$sysroot/usr/include/"

gamescope=$source/gamescope
unpack gamescope-$gamescope_version.tar.gz "$gamescope"
patch -s -p1 -d "$gamescope" <"$repo/tools/linux/gamescope.patch"
unpack reshade-696b14cd.tar.gz "$gamescope/src/reshade"
unpack SPIRV-Headers-d790ced7.tar.gz "$gamescope/thirdparty/SPIRV-Headers"
sub=$gamescope/subprojects
unpack wlroots-0.20.2.tar.gz "$sub/wlroots"
unpack libdisplay-info-0.4.0.tar.xz "$sub/libdisplay-info"
unpack vkroots-20733b93.tar.gz "$sub/vkroots"
for name in glm-0af55cce stb-5736b15f; do
    unpack "$name.tar.gz" "$sub/${name%-*}"
    cp -r "$sub/packagefiles/${name%-*}/." "$sub/${name%-*}/"
done
unpack wayland-1.26.0.tar.xz "$sub/wayland"
unpack wayland-protocols-1.50.tar.xz "$sub/wayland-protocols"
unpack libdrm-2.4.134.tar.xz "$sub/libdrm"
unpack pixman-0.46.4.tar.xz "$sub/pixman"
ln -s . "$sub/pixman/pixman/pixman-1" # (gamescope includes <pixman-1/pixman.h>)
unpack libxkbcommon-1.13.3.tar.gz "$sub/libxkbcommon"
# (which subproject gives which dependency, for those gamescope itself asks for without naming one)
provide() {
    printf '[wrap-file]\ndirectory = %s\n\n[provide]\ndependency_names = %s\n' "$1" "$2" >"$sub/$1.wrap"
}
provide wayland 'wayland-client, wayland-server'
provide libdrm libdrm
provide pixman pixman-1
provide libxkbcommon xkbcommon
# What wlroots asks for as Xwayland: the player's, where every distribution has it (the importer names another place in
# $WLR_XWAYLAND), and what every Xwayland since 22.1 can do.
mkdir "$sub/xserver"
cat >"$sub/xserver/meson.build" <<'EOF'
project('xserver')
meson.override_dependency('xwayland', declare_dependency(variables: {
  'xwayland': '/usr/bin/Xwayland',
  'have_listenfd': 'true',
  'have_no_touch_pointer_emulation': 'true',
  'have_force_xrandr_emulation': 'true',
  'have_terminate_delay': 'true',
}))
EOF
# (the options wlroots gives the X server's own source, which this stands for)
for name in xorg xephyr xwayland xnest xvfb; do
    echo "option('$name', type: 'boolean')"
done >"$sub/xserver/meson_options.txt"

# wayland-scanner writes the protocols' C code during the build: for this PC, of the same version.
echo "== building wayland-scanner" >&2
scanner=$build/scanner
CC=clang meson setup "$build/build-scanner" "$sub/wayland" --prefix "$scanner" --libdir lib --buildtype=release \
    --wrap-mode=nodownload -Dlibraries=false -Dtests=false -Ddocumentation=false -Ddtd_validation=false >"$build/scanner.log" ||
    { cat "$build/scanner.log" >&2; die "wayland-scanner cannot be configured (are expat's headers installed?)"; }
ninja -C "$build/build-scanner" -j "$jobs" install >"$build/scanner.log" || { cat "$build/scanner.log" >&2; exit 1; }
# The table of monitor makers (hwdata's pnp.ids) is for a real screen's name: empty here.
mkdir -p "$build/hwdata"
: >"$build/hwdata/pnp.ids"
printf 'pkgdatadir=%s\nName: hwdata\nDescription: none\nVersion: 0\n' "$build/hwdata" >"$scanner/lib/pkgconfig/hwdata.pc"
# Always as a build for another computer: only what is in the sysroot is found, never this system's.
flags="'--target=$triple', '--sysroot=$sysroot'"
clang --no-default-config --version >/dev/null 2>&1 && flags="'--no-default-config', $flags" # (Fedora's adds its own)
cat >"$build/cross.ini" <<EOF
[binaries]
c = ['clang', $flags]
cpp = ['clang++', $flags]
c_ld = 'lld'
cpp_ld = 'lld'
ar = '$(command -v llvm-ar || command -v ar)'
strip = '$strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-ffile-prefix-map=$work/=', '-ffunction-sections', '-fdata-sections']
cpp_args = ['-ffile-prefix-map=$work/=', '-ffunction-sections', '-fdata-sections']
c_link_args = ['-Wl,--gc-sections']
cpp_link_args = ['-Wl,--gc-sections', '-Wl,--exclude-libs,ALL']

[properties]
sys_root = '$sysroot'
pkg_config_libdir = ['$libs/pkgconfig', '$sysroot/usr/share/pkgconfig']
needs_exe_wrapper = $([ -n "$native" ] && echo false || echo true)

[host_machine]
system = 'linux'
cpu_family = '$arch'
cpu = '$arch'
endian = 'little'
EOF
printf "[built-in options]\npkg_config_path = ['%s']\n\n[binaries]\nc = 'clang'\ncpp = 'clang++'\n" \
    "$scanner/lib/pkgconfig" >"$build/native.ini"
echo "== configuring gamescope $gamescope_version" >&2
meson setup "$build/gamescope" "$gamescope" --cross-file "$build/cross.ini" --native-file "$build/native.ini" \
    --wrap-mode=nodownload --prefix /usr --buildtype=release --default-library=static -Dprefer_static=true -Db_pie=true \
    -Dpipewire=disabled -Drt_cap=disabled -Ddrm_backend=disabled -Dsdl2_backend=disabled -Davif_screenshots=disabled \
    -Dinput_emulation=disabled -Dbenchmark=disabled -Denable_gamescope_wsi_layer=false -Denable_openvr_support=false \
    -Denable_tests=false -Dwlroots:werror=false -Dwlroots:xcb-errors=disabled -Dwlroots:color-management=disabled \
    -Dwayland:tests=false -Dwayland:documentation=false -Dwayland:dtd_validation=false -Dwayland:scanner=false \
    -Dlibdrm:auto_features=disabled -Dlibdrm:tests=false \
    -Dpixman:tests=disabled -Dpixman:demos=disabled -Dpixman:gtk=disabled -Dpixman:libpng=disabled -Dpixman:openmp=disabled \
    -Dlibxkbcommon:enable-tools=false -Dlibxkbcommon:enable-x11=false -Dlibxkbcommon:enable-docs=false \
    -Dlibxkbcommon:enable-xkbregistry=false -Dlibxkbcommon:enable-bash-completion=false \
    -Dlibxkbcommon:xkb-config-root=/usr/share/X11/xkb -Dlibxkbcommon:x-locale-root=/usr/share/X11/locale \
    >"$build/configure.log" || { tail -n 40 "$build/configure.log" >&2; die "gamescope cannot be configured"; }
echo "== building gamescope" >&2
ninja -C "$build/gamescope" -j "$jobs" src/gamescope src/gamescopereaper >"$build/build.log" ||
    { grep -A 20 -m 5 -E 'error|FAILED' "$build/build.log" >&2; die "gamescope cannot be built (all of it: $build/build.log)"; }
"$strip" --strip-all -o "$out/lib/tools/gamescope" "$build/gamescope/src/gamescope"
"$strip" --strip-all -o "$out/lib/tools/gamescopereaper" "$build/gamescope/src/gamescopereaper"

# ---------------------------------------------------------------- Python

echo "== Python $python_version" >&2
# (Its modules are compiled here: the AppImage cannot be written to, and compiling them anew at each start takes half
# a second on a fast PC. By a Python of the same version that runs here.)
compiler=$out/lib/python/bin/python3
if [ -z "$native" ]; then
    fetch_python "$(uname -m)"
    unpack "$python_archive" "$build/python"
    compiler=$build/python/bin/python3
fi
fetch_python "$arch"
python3 "$repo/tools/linux/importer_python.py" "$downloads/$python_archive" \
    "$downloads/python-build-standalone-$python_release.tar.gz" "$arch" "$downloads" "$out/lib/python" "$out/licenses" >&2
"$compiler" -I -m compileall -q -j "$jobs" --invalidation-mode unchecked-hash -s "$out/lib/python" -p /python \
    "$out/lib/python/lib" || die "Python's modules cannot be compiled"

# ---------------------------------------------------------------- the licenses of what is built into gamescope

mkdir -p "$out/licenses/gamescope"
# license NAME FILE...: their texts, one after another; notice NAME FILE: the comment a source file begins with.
license() {
    local name=$1
    shift
    cat "$@" >"$out/licenses/gamescope/$name.txt"
}
notice() {
    awk '/^#/ {exit} {print}' "$2" >"$out/licenses/gamescope/$1.txt"
    grep -q 'Permission is hereby granted\|Redistribution and use' "$out/licenses/gamescope/$1.txt" ||
        die "$2 does not begin with its license"
}
license gamescope "$gamescope/LICENSE"
license reshade "$gamescope/src/reshade/LICENSE.md"
license NVIDIAImageScaling "$gamescope/src/shaders/NVIDIAImageScaling/licence.txt"
notice FidelityFX-FSR "$gamescope/src/shaders/ffx_a.h"
notice Snapdragon-GSR "$gamescope/src/shaders/sgsr1.h"
notice sol2 "$gamescope/thirdparty/sol/sol.hpp"
license SPIRV-Headers "$gamescope/thirdparty/SPIRV-Headers/LICENSE"
license Vulkan-Headers "$source/Vulkan-Headers/LICENSE.md" "$source"/Vulkan-Headers/LICENSES/*.txt
license glm "$sub/glm/copying.txt"
license stb "$sub/stb/LICENSE"
license wlroots "$sub/wlroots/LICENSE"
license libdisplay-info "$sub/libdisplay-info/LICENSE"
license vkroots "$sub/vkroots/LICENSE" "$sub"/vkroots/LICENSES/*
license wayland "$sub/wayland/COPYING"
license wayland-protocols "$sub/wayland-protocols/COPYING"
notice libdrm "$sub/libdrm/xf86drm.c"
license pixman "$sub/pixman/COPYING"
license libxkbcommon "$sub/libxkbcommon/LICENSE"
for package in "$sysroot"/usr/share/doc/{libx,libice,libsm,libffi8,libluajit}*; do
    case $package in *-headers) continue ;; esac
    if [ -f "$package/copyright" ]; then license "$(basename "$package")" "$package/copyright"; fi
done

# ---------------------------------------------------------------- does it work

for program in gamescope gamescopereaper; do
    for library in $(readelf -d "$out/lib/tools/$program" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'); do
        case $library in
            libc.so.6 | libm.so.6 | libstdc++.so.6 | libgcc_s.so.1 | ld-linux-*) ;;
            *) die "$program needs $library, which should be built into it" ;;
        esac
    done
    if grep -aqF -- "$work" "$out/lib/tools/$program"; then die "$program names this computer's folders"; fi
done
if [ -n "$native" ]; then
    env -i "$out/lib/tools/gamescope" --version 2>&1 | grep -qF "gamescope version $gamescope_version" ||
        die "the built gamescope does not start"
    env -i "$out/lib/python/bin/python3" -I -c 'import numpy.fft, numpy.linalg, numpy.random, PIL.Image, PIL.ImageDraw
import PIL.ImageFilter, bz2, ctypes, json, lzma, mmap, ssl, tarfile, urllib.request, wave, zipfile' ||
        die "the made Python does not work"
fi
echo "== $out: $(du -sh "$out/lib/python" | cut -f1) Python, $(du -sh "$out/lib/tools" | cut -f1) gamescope" >&2
