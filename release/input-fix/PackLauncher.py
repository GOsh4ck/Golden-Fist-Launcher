"""Package the locally compiled native launcher from the pack's source archive."""
from pathlib import Path
import sys
import zipfile

root, archive, stub, output, revision = sys.argv[1:]
sys.path.insert(0, str(Path(root) / 'launcher' / 'windows'))
import make_launcher_exe as launcher

def sources(_allow_dirty):
    with zipfile.ZipFile(archive) as source:
        return {entry.filename: source.read(entry) for entry in source.infolist() if not entry.is_dir()}

def revision_info(*args):
    if args == ('rev-parse', 'HEAD'):
        return revision.encode('ascii') + b'\n'
    if args == ('rev-parse', '--abbrev-ref', 'HEAD'):
        return b'HEAD\n'
    raise RuntimeError(f'Unexpected packaging command: {args}')

launcher.tracked = sources
launcher.git = revision_info
sys.argv = [sys.argv[0], '--stub', stub, output]
launcher.main()
