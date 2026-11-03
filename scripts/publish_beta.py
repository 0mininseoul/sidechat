"""Put the notarized DMG on the unlisted beta page of sidechat.youngmin.app and deploy the site.

The page lives at the path in site/beta-path.txt, is kept out of search, and is linked from nowhere; the people
invited to the beta get the address directly (beta design: 직접 아는 5명). Run `npm run package` first."""
import argparse
import datetime
import hashlib
import html
import json
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / 'site'
BETA_PATH = re.compile(r'^beta/[a-z0-9]{10}$')


def beta_path(text):
    path = text.strip()
    if not BETA_PATH.fullmatch(path):
        raise SystemExit('site/beta-path.txt must hold beta/ and ten lowercase letters or digits')
    return path


def render_page(template, **values):
    page = template
    for key, value in values.items():
        page = page.replace('{{' + key + '}}', html.escape(str(value), quote=True))
    if '{{' in page:
        raise SystemExit('The beta page template has an unfilled field')
    return page


def size_label(size):
    return f'{size / 1_000_000:.1f}MB' if size >= 100_000 else f'{size // 1000}KB'


def notarized(dmg):
    stapled = subprocess.run(['xcrun', 'stapler', 'validate', str(dmg)], capture_output=True).returncode == 0
    assessed = subprocess.run(['spctl', '-a', '-t', 'open', '--context', 'context:primary-signature', str(dmg)], capture_output=True).returncode == 0
    return stapled and assessed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--no-deploy', action='store_true', help='write the page but do not deploy')
    args = parser.parse_args()
    version = json.loads((ROOT / 'package.json').read_text())['version']
    dmg = ROOT / f'build/release/Sidechat-{version}.dmg'
    if not dmg.exists() or not notarized(dmg):
        raise SystemExit(f'{dmg.relative_to(ROOT)} is missing or not notarized; run npm run package first')
    path = beta_path((SITE / 'beta-path.txt').read_text())
    folder = SITE / path
    shutil.rmtree(SITE / 'beta', ignore_errors=True)
    folder.mkdir(parents=True)
    shutil.copy2(dmg, folder / dmg.name)
    data = dmg.read_bytes()
    page = render_page((SITE / 'beta.template.html').read_text(), version=version, file=f'/{path}/{dmg.name}', size=size_label(len(data)),
                       sha256=hashlib.sha256(data).hexdigest(), date=datetime.date.today().strftime('%Y년 %m월 %d일'))
    (folder / 'index.html').write_text(page)
    # The site drops trailing slashes, so the page lives at /beta/<id> and links its file by full path.
    url = f'https://sidechat.youngmin.app/{path}'
    if not args.no_deploy:
        subprocess.run(['vercel', 'deploy', '--prod', '--yes', '--scope', '0minseouls-projects'], cwd=SITE, check=True)
    print('Beta page:', url)


if __name__ == '__main__':
    main()
