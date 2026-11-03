import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from publish_beta import beta_path, render_page, size_label  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]


class PublishTests(unittest.TestCase):
    def test_the_beta_path_is_one_unguessable_folder(self):
        self.assertEqual(beta_path('beta/kd0c6bily9\n'), 'beta/kd0c6bily9')
        for bad in ['beta/short', 'beta/../privacy', '/beta/kd0c6bily9', 'kd0c6bily9']:
            with self.assertRaises(SystemExit):
                beta_path(bad)
        beta_path((ROOT / 'site/beta-path.txt').read_text())

    def test_the_page_is_filled_and_escaped(self):
        page = render_page('<a href="{{file}}">{{version}}</a>', file='Sidechat-0.1.3.dmg', version='<b>')
        self.assertEqual(page, '<a href="Sidechat-0.1.3.dmg">&lt;b&gt;</a>')
        with self.assertRaises(SystemExit):
            render_page('{{file}} {{missing}}', file='x')

    def test_the_real_template_has_every_field_filled(self):
        template = (ROOT / 'site/beta.template.html').read_text()
        page = render_page(template, version='0.1.3', file='/beta/kd0c6bily9/Sidechat-0.1.3.dmg', size='0.7MB', sha256='0' * 64, date='2026년 11월 03일')
        self.assertIn('noindex', page)
        self.assertIn('href="/beta/kd0c6bily9/Sidechat-0.1.3.dmg"', page)

    def test_sizes_read_naturally(self):
        self.assertEqual(size_label(710_719), '0.7MB')
        self.assertEqual(size_label(52_000), '52KB')


if __name__ == '__main__':
    unittest.main()
