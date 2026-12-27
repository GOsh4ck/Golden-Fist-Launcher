"""Unit tests of the programs a hidden session runs (ttt2char/hidden.py: the player's own first, else the launcher's)
and of what stands in for pactl (ttt2char/pulse.py), with made-up programs and a made-up sound server.

    python3 -m unittest discover tools/characters/tests
"""
import contextlib
import io
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

from ttt2char import hidden, pulse                    # noqa: E402
from ttt2char.tekken7 import autodump                 # noqa: E402


@unittest.skipIf(os.name == 'nt', 'Linux runs the games hidden with these programs')
class Programs(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix='ttt2-hidden-')
        self.addCleanup(shutil.rmtree, self.folder)
        self.own = os.path.join(self.folder, 'bin')
        os.makedirs(self.own)
        self.ours = self.program('tools', 'gamescope')
        environment = {'PATH': self.own, 'TTT2_GAMESCOPE': self.ours}
        for patch in (mock.patch.dict(os.environ, environment, clear=True),
                      mock.patch.object(hidden, 'XWAYLAND', os.path.join(self.folder, 'usr', 'Xwayland')),
                      mock.patch.object(pulse, 'library', lambda: object())):
            patch.start()
            self.addCleanup(patch.stop)

    def program(self, *names):
        path = os.path.join(self.folder, *names)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write('#!/bin/sh\n')
        os.chmod(path, 0o755)
        return path

    def test_the_players_own_come_first(self):
        gamescope, pactl = self.program('bin', 'gamescope'), self.program('bin', 'pactl')
        self.assertEqual((hidden.gamescope(), hidden.pactl()), (gamescope, [pactl]))
        self.assertIsNone(hidden.missing(with_sound=True))       # (its package brought the Xwayland it knows)
        self.assertEqual((hidden.xwayland_missing(), hidden.environment()), (False, {}))

    def test_the_launchers_where_there_are_none(self):
        self.program('usr', 'Xwayland')
        self.assertEqual(hidden.gamescope(), self.ours)
        self.assertEqual(hidden.pactl(), [sys.executable, os.path.abspath(pulse.__file__)])
        self.assertIsNone(hidden.missing(with_sound=True))
        self.assertEqual(hidden.environment(), {})

    def test_an_xwayland_elsewhere_is_named(self):
        elsewhere = self.program('bin', 'Xwayland')
        self.assertIsNone(hidden.missing(with_sound=True))
        self.assertEqual(hidden.environment(), {'WLR_XWAYLAND': elsewhere})

    def test_what_is_missing(self):
        self.assertEqual(hidden.missing(with_sound=True), 'Xwayland')
        self.assertTrue(hidden.xwayland_missing())
        self.program('usr', 'Xwayland')
        with mock.patch.object(pulse, 'library', lambda: None):
            self.assertEqual(hidden.missing(with_sound=True), 'pactl')
            self.assertIsNone(hidden.missing(with_sound=False))
        for named in ('', os.path.join(self.folder, 'none')):
            os.environ['TTT2_GAMESCOPE'] = named
            self.assertEqual((hidden.missing(with_sound=False), hidden.xwayland_missing()), ('gamescope', False))
        del os.environ['TTT2_GAMESCOPE']
        self.assertEqual(hidden.missing(with_sound=False), 'gamescope')


class Pulse(unittest.TestCase):
    """pulse.py's words and lines are pactl's, as autodump.py gives and reads them."""

    def setUp(self):
        test = self
        self.asked, self.closed = [], 0

        class Server:
            def modules(self):
                return [(7, 'module-other', ''), (42, 'module-null-sink', 'sink_name=%s' % autodump.SINK)]

            def load(self, name, arguments):
                test.asked.append((name, arguments))
                return 42

            def unload(self, number):
                raise OSError('No such entity')

            def close(self):
                test.closed += 1

        patch = mock.patch.object(pulse, 'Server', Server)
        patch.start()
        self.addCleanup(patch.stop)

    def say(self, *words):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            result = pulse.main(list(words))
        return result, out.getvalue()

    def test_the_silent_output_is_found(self):
        result, lines = self.say('list', 'short', 'modules')
        self.assertIsNone(result)
        with mock.patch.object(autodump, '_pactl', lambda *words, **_: lines):
            self.assertEqual(autodump._sink_modules(), ['42'])

    def test_a_module_is_loaded(self):
        self.assertEqual(self.say('load-module', 'module-null-sink', 'sink_name=a', 'b=\'c="d e"\''), (None, '42\n'))
        self.assertEqual(self.asked, [('module-null-sink', 'sink_name=a b=\'c="d e"\'')])
        self.assertEqual(self.closed, 1)

    def test_a_refusal_is_said(self):
        self.assertEqual(self.say('unload-module', '42'), ('pulse.py: No such entity', ''))
        self.assertEqual(self.closed, 1)

    def test_other_words_are_not_known(self):
        for words in ((), ('info',), ('load-module',), ('unload-module', 'module-null-sink')):
            self.assertEqual(self.say(*words), (pulse.__doc__, ''))


if __name__ == '__main__':
    unittest.main()
