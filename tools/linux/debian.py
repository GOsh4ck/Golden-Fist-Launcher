#!/usr/bin/env python3
"""The C library's and the desktop's development files that the AppImage's own programs are built against: Debian 12's
packages (glibc 2.36, older than any system the launcher is for), pinned in debian.lock.json, so that what is built on
a newer system starts on an older one, the same on x86-64 and ARM64.

    tools/linux/debian.py fetch ARCH DOWNLOADS FOLDER SET...    the sets' packages, unpacked into FOLDER (made anew)
    tools/linux/debian.py relock                                (maintainers) the lock anew from Debian's index

ARCH: x86_64 or aarch64. DOWNLOADS keeps the .deb files; each is checked against its SHA-256. The packages of a set are
named here; what they depend on is not followed: a set names all it needs. Needs only Python 3.
"""
import argparse
import hashlib
import io
import json
import lzma
import os
import re
import shutil
import sys
import tarfile
import time
import urllib.request

LOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'debian.lock.json')
SUITE = 'bookworm'
ARCHES = {'x86_64': 'amd64', 'aarch64': 'arm64'}
# Debian's archive, and its permanent copy of every day's (a package leaves the first with a later point release).
ARCHIVE = 'https://deb.debian.org/debian/'
SNAPSHOT = 'https://snapshot.debian.org/archive/debian/%s/'
SETS = {
    # glibc and the kernel's headers: what the kit gives the player's build, and all of the C library there is.
    'c': ['libc6', 'libc6-dev', 'linux-libc-dev'],
    # What SDL's video, sound and input are compiled against. It opens these libraries when it runs: only their
    # headers, and their names (the .so files), are read here.
    'desktop': [
        'x11proto-dev', 'xtrans-dev', 'libx11-dev', 'libx11-6', 'libx11-xcb-dev', 'libx11-xcb1', 'libxau-dev', 'libxau6',
        'libxdmcp-dev', 'libxdmcp6', 'libxcb1-dev', 'libxcb1', 'libxext-dev', 'libxext6', 'libxrandr-dev', 'libxrandr2',
        'libxrender-dev', 'libxrender1', 'libxcursor-dev', 'libxcursor1', 'libxfixes-dev', 'libxfixes3', 'libxi-dev',
        'libxi6', 'libxss-dev', 'libxss1', 'libxtst-dev', 'libxtst6', 'libxkbcommon-dev', 'libxkbcommon0',
        'libwayland-dev', 'libwayland-client0', 'libwayland-cursor0', 'libwayland-egl1', 'libwayland-server0',
        'libdecor-0-dev', 'libdecor-0-0', 'libpulse-dev', 'libpulse0', 'libpipewire-0.3-dev', 'libpipewire-0.3-0',
        'libspa-0.2-dev', 'libasound2-dev', 'libasound2', 'libudev-dev', 'libudev1', 'libdbus-1-dev', 'libdbus-1-3',
        'libusb-1.0-0-dev', 'libusb-1.0-0', 'libdrm-dev', 'libdrm2', 'libgbm-dev', 'libgbm1', 'libegl-dev', 'libegl1', 'libgl-dev', 'libgl1', 'libgles-dev',
        'libgles2', 'libglx-dev', 'libffi-dev', 'libffi8', 'libglib2.0-0', 'libglib2.0-dev'],
    # The Vulkan loader, for its name and the names of its functions: the game links the player's own.
    'vulkan': ['libvulkan1'],
    # What gamescope is built with (importer_tools.sh), beside 'c': GCC's C++ library, and the X libraries, libffi and
    # LuaJIT, whose static libraries go into it. (Vulkan's loader is the player's: only its name is read.)
    'gamescope': [
        'libgcc-12-dev', 'libgcc-s1', 'libstdc++-12-dev', 'libstdc++6', 'x11proto-dev', 'xtrans-dev', 'libx11-dev',
        'libxau-dev', 'libxdmcp-dev', 'libxcb1-dev', 'libxcb-composite0-dev', 'libxcb-ewmh-dev', 'libxcb-icccm4-dev',
        'libxcb-render0-dev', 'libxcb-res0-dev', 'libxcb-shape0-dev', 'libxcb-shm0-dev', 'libxcb-xfixes0-dev',
        'libxcomposite-dev', 'libxcursor-dev', 'libxdamage-dev', 'libxext-dev', 'libxfixes-dev', 'libxi-dev',
        'libxmu-dev', 'libxmu-headers', 'libxrender-dev', 'libxres-dev', 'libxt-dev', 'libice-dev', 'libsm-dev',
        'libxtst-dev', 'libxxf86vm-dev', 'libffi-dev', 'libffi8', 'libluajit-5.1-dev', 'libvulkan-dev', 'libvulkan1'],
}


def die(text):
    sys.exit('debian.py: %s' % text)


def download(urls, what):
    """The first of `urls` that answers, three tries each."""
    error = None
    for attempt in range(3):
        for url in urls:
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'debian.py'}),
                                            timeout=60) as answer:
                    return answer.read()
            except OSError as e:
                error = '%s: %s' % (url, e)
        time.sleep(2 * attempt + 1)
    die('cannot download %s (%s)' % (what, error))


def relock():
    release = download([ARCHIVE + 'dists/%s/Release' % SUITE], 'the index').decode()
    date = re.search(r'^Date: (.*)$', release, re.M).group(1)
    stamp = time.strftime('%Y%m%dT235959Z', time.strptime(date, '%a, %d %b %Y %H:%M:%S %Z'))
    sums = dict((name, digest) for digest, name in re.findall(r'^ ([0-9a-f]{64}) +\d+ (\S+)$', release, re.M))
    lock = {'suite': SUITE, 'version': re.search(r'^Version: (.*)$', release, re.M).group(1), 'snapshot': stamp,
            'packages': {}}
    wanted = {name for names in SETS.values() for name in names}
    for arch, debian in ARCHES.items():
        index = 'main/binary-%s/Packages.xz' % debian
        packed = download([ARCHIVE + 'dists/%s/%s' % (SUITE, index)], index)
        if hashlib.sha256(packed).hexdigest() != sums[index]:
            die('%s is not what the Release file says' % index)
        found = {}
        for entry in lzma.decompress(packed).decode().split('\n\n'):
            fields = dict(re.findall(r'^([A-Za-z0-9-]+): (.*)$', entry, re.M))
            if fields.get('Package') in wanted:
                found[fields['Package']] = {
                    'version': fields['Version'], 'source': fields.get('Source', fields['Package']),
                    'file': fields['Filename'], 'size': int(fields['Size']), 'sha256': fields['SHA256']}
        missing = wanted - set(found)
        if missing:
            die('%s has no %s' % (debian, ', '.join(sorted(missing))))
        lock['packages'][arch] = dict(sorted(found.items()))
    with open(LOCK, 'w') as f:
        json.dump(lock, f, indent=1)
        f.write('\n')
    print('%s: Debian %s, %d packages for each processor' % (LOCK, lock['version'], len(wanted)))


def data_of(deb, name):
    """The package's files: the data.tar.* member of the ar archive that a .deb is."""
    if deb[:8] != b'!<arch>\n':
        die('%s is no .deb' % name)
    at = 8
    while at + 60 <= len(deb):
        header = deb[at:at + 60]
        size = int(header[48:58])
        if header[:16].decode().strip().rstrip('/').startswith('data.tar'):
            return tarfile.open(fileobj=io.BytesIO(deb[at + 60:at + 60 + size]))
        at += 60 + size + size % 2
    die('%s holds no data.tar' % name)


def fetch(arch, downloads, folder, sets):
    with open(LOCK) as f:
        lock = json.load(f)
    if arch not in ARCHES:
        die("unknown processor '%s' (%s)" % (arch, ' or '.join(ARCHES)))
    unknown = [name for name in sets if name not in SETS]
    if unknown:
        die('no set named %s (%s)' % (', '.join(unknown), ', '.join(SETS)))
    os.makedirs(downloads, exist_ok=True)
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    # (/lib is /usr/lib, as on every present system: a package may name either.)
    os.makedirs(os.path.join(folder, 'usr', 'lib'))
    for name in ('lib', 'lib64'):
        os.makedirs(os.path.join(folder, 'usr', name), exist_ok=True)
        os.symlink('usr/' + name, os.path.join(folder, name))
    for name in dict.fromkeys(name for one in sets for name in SETS[one]):
        entry = lock['packages'][arch].get(name) or die('the lock has no %s: relock' % name)
        path = os.path.join(downloads, os.path.basename(entry['file']))
        deb = None
        if os.path.isfile(path):
            with open(path, 'rb') as f:
                deb = f.read()
        if deb is None or hashlib.sha256(deb).hexdigest() != entry['sha256']:
            deb = download([ARCHIVE + entry['file'], SNAPSHOT % lock['snapshot'] + entry['file']], name)
            got = hashlib.sha256(deb).hexdigest()
            if got != entry['sha256']:
                die('%s is not the pinned one: its SHA-256 is %s, not %s' % (entry['file'], got, entry['sha256']))
            with open(path + '.part', 'wb') as f:
                f.write(deb)
            os.replace(path + '.part', path)
        with data_of(deb, name) as data:
            for member in data:
                target = os.path.normpath(member.name)
                if target.startswith(('/', '..')):
                    die('%s holds %s' % (name, member.name))
                if member.isdir() or target == '.':
                    continue
                out = os.path.join(folder, target)
                os.makedirs(os.path.dirname(out), exist_ok=True)
                if os.path.lexists(out):
                    os.remove(out)
                if member.issym():
                    # (an absolute link stays inside the folder)
                    link = member.linkname
                    if link.startswith('/'):
                        link = os.path.relpath(link.lstrip('/'), os.path.dirname(target) or '.')
                    os.symlink(link, out)
                elif member.islnk():
                    shutil.copyfile(os.path.join(folder, os.path.normpath(member.linkname)), out)
                elif member.isfile():
                    with data.extractfile(member) as source, open(out, 'wb') as f:
                        shutil.copyfileobj(source, f)
                    os.chmod(out, member.mode & 0o755 | 0o600)
    print('%s: Debian %s, %s, for %s' % (folder, lock['version'], ' and '.join(sets), arch))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    commands = parser.add_subparsers(dest='command', required=True)
    one = commands.add_parser('fetch')
    one.add_argument('arch')
    one.add_argument('downloads')
    one.add_argument('folder')
    one.add_argument('sets', nargs='+')
    commands.add_parser('relock')
    args = parser.parse_args()
    if args.command == 'relock':
        relock()
    else:
        fetch(args.arch, args.downloads, args.folder, args.sets)


if __name__ == '__main__':
    main()
