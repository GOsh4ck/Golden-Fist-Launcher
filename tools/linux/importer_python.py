#!/usr/bin/env python3
"""The Python that importer_tools.sh puts into the AppImage: a build of python-build-standalone with numpy and Pillow,
without what the character importer never uses.

    tools/linux/importer_python.py PYTHON LICENSES ARCH DOWNLOADS FOLDER LICENSE_FOLDER

PYTHON: the build's install_only_stripped archive. LICENSES: python-build-standalone's own sources, which hold the
license texts of the libraries in it. DOWNLOADS keeps the wheels, those that the launcher would download for this
Python version (tools/characters/ttt2char/python_packages.lock.json), checked as it does. FOLDER is made anew.
"""
import fnmatch
import glob
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, '..', 'characters'))
from ttt2char import python_packages                                                                       # noqa: E402

# Left out of Python itself (paths below its folder; a pattern takes a folder whole): Tk and its programs, pip, what
# programs that embed or extend Python need, tests, the interactive prompt, and the modules for databases and
# terminals, with their libraries (Berkeley DB, SQLite, ncurses, libedit, libuuid).
UNUSED = ('include', 'share', 'bin/*', 'lib/*.so*', 'lib/pkgconfig', 'lib/tcl*', 'lib/tk*', 'lib/itcl*', 'lib/thread*',
          'lib/python3.*/config-*', 'lib/python3.*/site-packages/*', 'lib/python3.*/ensurepip', 'lib/python3.*/idlelib',
          'lib/python3.*/tkinter', 'lib/python3.*/turtle*', 'lib/python3.*/test', 'lib/python3.*/pydoc*',
          'lib/python3.*/venv', 'lib/python3.*/_pyrepl', 'lib/python3.*/curses', 'lib/python3.*/dbm',
          'lib/python3.*/sqlite3', 'lib/python3.*/__pycache__') + tuple(
    'lib/python3.*/lib-dynload/%s.*' % name for name in
    ('_curses', '_curses_panel', '_dbm', '_sqlite3', '_tkinter', '_uuid', 'readline', '_xxtestfuzz', 'xxsubtype'))
KEPT = ('bin/python3', 'bin/python3.*[0-9]')
# ... and of the packages: tests, type hints, what extensions are compiled with, and Pillow's parts for the picture
# formats, fonts, colour profiles and Tk (their libraries go with them: unneeded_libraries).
UNUSED_PACKAGES = ('**/*.pyi', '**/*.pxd', '**/*.a', '**/tests', '**/py.typed', 'numpy/f2py', 'numpy/typing',
                   'numpy/_pyinstaller', 'numpy/_core/include', 'numpy/_core/lib', 'numpy/_core/_*_tests.*.so',
                   'numpy/_core/_simd.*.so', 'PIL/_avif.*', 'PIL/_webp.*', 'PIL/_imagingft.*', 'PIL/_imagingcms.*',
                   'PIL/_imagingtk.*', '*.dist-info')
# The license texts of what is linked into the modules kept.
LIBRARIES = ('bzip2', 'cpython', 'expat', 'libffi', 'liblzma', 'mpdecimal', 'openssl-3', 'zlib', 'zlib-ng', 'zstd')
# Libraries every system has.
SYSTEM = re.compile(r'(lib(c|m|dl|pthread|util|rt|z|gcc_s|stdc\+\+)|ld-linux-.*)\.so\.\d+$')

CERTIFICATES = '''"""Where this system keeps its certificates: the OpenSSL in this Python looks in /etc/ssl only (Debian's and Arch's
place). (Written by tools/linux/importer_python.py.)"""
import os

if not (os.environ.get('SSL_CERT_FILE') or os.environ.get('SSL_CERT_DIR') or os.path.exists('/etc/ssl/cert.pem')):
    for _path in ('/etc/ssl/certs/ca-certificates.crt', '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem',
                  '/etc/pki/tls/certs/ca-bundle.crt', '/etc/ssl/ca-bundle.pem'):
        if os.path.exists(_path):
            os.environ['SSL_CERT_FILE'] = _path
            break
'''


def die(text):
    sys.exit('importer_python.py: %s' % text)


def prune(folder, unused, kept=()):
    """Removes what a pattern of `unused` names (below the folder; a folder whole) and none of `kept` does."""
    names = lambda patterns: {name for p in patterns for name in glob.glob(p, root_dir=folder, recursive=True)}
    for name in sorted(names(unused) - names(kept)):
        path = os.path.join(folder, name)
        if os.path.isdir(path) and not os.path.islink(path):
            shutil.rmtree(path)
        elif os.path.lexists(path):                         # (else it went with its folder)
            os.remove(path)


def needed(path):
    said = subprocess.run(['readelf', '-dW', path], capture_output=True, text=True, check=True).stdout
    return re.findall(r'\(NEEDED\).*\[(.*)\]', said)


def digest(path):
    with open(path, 'rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def programs(folder):
    """The ELF files in it, by name."""
    out = {}
    for root, _, files in os.walk(folder):
        for name in files:
            path = os.path.join(root, name)
            if not os.path.islink(path):
                with open(path, 'rb') as f:
                    if f.read(4) == b'\x7fELF':
                        out[name] = path
    return out


def unneeded_libraries(packages):
    """Removes the libraries the wheels brought (numpy.libs, pillow.libs) that no module left needs, itself or through
    another, and checks that all else is there or the system's."""
    there = programs(packages)
    wanted, look = set(), [name for name, path in there.items() if '.libs' not in os.path.dirname(path)]
    while look:
        for name in needed(there[look.pop()]):
            if name in there and name not in wanted:
                look.append(name)
            wanted.add(name)
    for name, path in there.items():
        if '.libs' in os.path.dirname(path) and name not in wanted:
            os.remove(path)
    lacking = sorted(name for name in wanted - set(there) if not SYSTEM.match(name))
    if lacking:
        die('numpy and Pillow need %s, which neither they nor every system has' % ', '.join(lacking))


def main():
    if len(sys.argv) != 7:
        sys.exit(__doc__)
    archive, licenses, arch, downloads, folder, license_folder = sys.argv[1:]
    shutil.rmtree(folder, ignore_errors=True)
    parent = os.path.dirname(os.path.abspath(folder))
    with tarfile.open(archive) as tar:                      # (its one top folder is "python")
        tar.extractall(parent, filter='tar')
    if os.path.basename(folder) != 'python':
        os.rename(os.path.join(parent, 'python'), folder)
    prune(folder, UNUSED, KEPT)
    version = next(name for name in os.listdir(os.path.join(folder, 'lib')) if name.startswith('python3.'))
    library = os.path.join(folder, 'lib', version)

    packages = os.path.join(library, 'site-packages')
    os.makedirs(packages, exist_ok=True)
    pinned = python_packages.load()[arch].get(version[len('python'):]) or die('no wheels are pinned for ' + version)
    for entry in pinned:
        wheel = os.path.join(downloads, os.path.basename(entry['url']))
        if not os.path.isfile(wheel) or digest(wheel) != entry['sha256']:
            print('== downloading %s' % os.path.basename(wheel), file=sys.stderr)
            python_packages._download(entry, wheel + '.part', 0, entry['size'], lambda *words: None)
            os.replace(wheel + '.part', wheel)
        python_packages._unpack(wheel, packages)
    # The license texts: the wheels' own, and python-build-standalone's.
    for info in fnmatch.filter(os.listdir(packages), '*.dist-info'):
        shutil.copytree(os.path.join(packages, info, 'licenses'), os.path.join(license_folder, info.split('-')[0]))
    with tarfile.open(licenses) as tar:
        for member in tar:
            found = re.fullmatch(r'[^/]+/LICENSE\.(.+)\.txt', member.name)
            if found and found.group(1) in LIBRARIES:
                target = os.path.join(license_folder, 'python', found.group(1) + '.txt')
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with tar.extractfile(member) as source, open(target, 'wb') as out:
                    shutil.copyfileobj(source, out)
    missing = [name for name in LIBRARIES if not os.path.isfile(os.path.join(license_folder, 'python', name + '.txt'))]
    if missing:
        die('%s has no license text for %s' % (os.path.basename(licenses), ', '.join(missing)))
    prune(packages, UNUSED_PACKAGES)
    unneeded_libraries(packages)
    with open(os.path.join(packages, 'sitecustomize.py'), 'w', encoding='utf-8') as f:
        f.write(CERTIFICATES)
    print('%s: Python %s with %s, for %s' % (folder, version[len('python'):], ' and '.join(
        '%s %s' % (e['name'], e['version']) for e in pinned), arch))


if __name__ == '__main__':
    main()
