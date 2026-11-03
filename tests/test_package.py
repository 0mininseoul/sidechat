import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from package import extension_files, notary_accepted  # noqa: E402
from signing import release_identity  # noqa: E402

LISTING = '''  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Developer ID Application: Synthetic Name (TEAM000001)"
  2) 89ABCDEF0123456789ABCDEF0123456789ABCDEF "Apple Development: Synthetic Name (TEAM000002)"
'''


class PackageTests(unittest.TestCase):
    def test_a_release_is_signed_with_developer_id(self):
        self.assertEqual(release_identity(LISTING, None), 'Developer ID Application: Synthetic Name (TEAM000001)')
        self.assertEqual(release_identity(LISTING, 'Other'), 'Other')
        with self.assertRaises(SystemExit):
            release_identity('  1) 89AB "Apple Development: Synthetic Name (TEAM000002)"\n', None)

    def test_only_an_accepted_submission_passes(self):
        self.assertTrue(notary_accepted(json.dumps({'status': 'Accepted', 'id': 'x'})))
        self.assertFalse(notary_accepted(json.dumps({'status': 'Invalid', 'id': 'x'})))
        self.assertFalse(notary_accepted('not json'))

    def test_the_bundled_extension_leaves_tests_out(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ['manifest.json', 'sidepanel.html', 'src/a.mjs', 'icons/i.png', 'tests/a.test.mjs', '.DS_Store']:
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text('x')
            self.assertEqual(sorted(str(p.relative_to(root)) for p in extension_files(root)),
                             ['icons/i.png', 'manifest.json', 'sidepanel.html', 'src/a.mjs'])


if __name__ == '__main__':
    unittest.main()
