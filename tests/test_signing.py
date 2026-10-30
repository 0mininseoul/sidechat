import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from signing import signing_identity  # noqa: E402

LISTING = '''  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Developer ID Application: Synthetic Name (TEAM000001)"
  2) 89ABCDEF0123456789ABCDEF0123456789ABCDEF "Apple Development: Synthetic Name (TEAM000002)"
     2 valid identities found
'''


class SigningTests(unittest.TestCase):
    def test_an_explicit_identity_wins(self):
        self.assertEqual(signing_identity(LISTING, 'Other Identity'), 'Other Identity')

    def test_apple_development_is_used_when_present(self):
        self.assertEqual(signing_identity(LISTING, None), 'Apple Development: Synthetic Name (TEAM000002)')

    def test_ad_hoc_without_a_development_identity(self):
        self.assertEqual(signing_identity('     0 valid identities found\n', None), '-')

    def test_an_empty_override_means_ad_hoc(self):
        self.assertEqual(signing_identity(LISTING, ''), '-')


if __name__ == '__main__':
    unittest.main()
