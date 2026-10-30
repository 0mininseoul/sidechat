import pathlib
import re
import unittest

SOURCES = pathlib.Path(__file__).resolve().parents[1] / 'Sources'
# Only ShowInKakao.swift may bring KakaoTalk forward. Mouse events are never synthesized.
FORBIDDEN = [r'\.activate\(', r'NSApplication\.shared\.activate', r'kAXRaiseAction', r'"AXRaise"',
             r'kAXFrontmostAttribute', r'CGEvent\(mouseEventSource']


class StaticGuardTests(unittest.TestCase):
    def test_activation_only_in_show_in_kakao(self):
        for path in SOURCES.glob('*.swift'):
            if path.name == 'ShowInKakao.swift':
                continue
            text = path.read_text(encoding='utf-8')
            for pattern in FORBIDDEN:
                with self.subTest(file=path.name, pattern=pattern):
                    self.assertIsNone(re.search(pattern, text))


if __name__ == '__main__':
    unittest.main()
