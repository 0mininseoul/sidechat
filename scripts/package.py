"""Build the notarized beta installer: Sidechat.app with the host and the extension inside, in a signed DMG.

Run after a clean checkout with `python3 scripts/package.py` (or `--no-notarize` for a local look). The output stays
in build/release and is never committed. Notarization uses the keychain profile in SIDECHAT_NOTARY_PROFILE."""
import argparse
import json
import os
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from signing import release_identity  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
RELEASE = BUILD / 'release'


def extension_files(root):
    """The files Chrome loads; tests and Finder litter stay out of the bundle."""
    return sorted(p for p in Path(root).rglob('*') if p.is_file() and 'tests' not in p.relative_to(root).parts and p.name != '.DS_Store')


def notary_accepted(output):
    try:
        return json.loads(output).get('status') == 'Accepted'
    except ValueError:
        return False


def run(*command):
    subprocess.run([str(c) for c in command], check=True)


def sign(path, identity, identifier=None):
    command = ['codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', identity]
    if identifier:
        command += ['--identifier', identifier]
    run(*command, path)


def notarize(path, profile, staple):
    result = subprocess.run(['xcrun', 'notarytool', 'submit', str(path), '--keychain-profile', profile, '--wait', '--timeout', '30m',
                             '--output-format', 'json'], capture_output=True, text=True)
    if not notary_accepted(result.stdout):
        raise SystemExit('Notarization did not accept ' + path.name + ': ' + (result.stdout or result.stderr)[-400:])
    run('xcrun', 'stapler', 'staple', staple)


def build_app(version, identity):
    app = RELEASE / 'Sidechat.app'
    shutil.rmtree(app, ignore_errors=True)
    (app / 'Contents/MacOS').mkdir(parents=True)
    info = {'CFBundleIdentifier': 'com.sidechat.app', 'CFBundleName': 'Sidechat', 'CFBundleDisplayName': 'Sidechat',
            'CFBundleExecutable': 'Sidechat', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': version,
            'CFBundleVersion': '1', 'LSMinimumSystemVersion': '26.0', 'LSApplicationCategoryType': 'public.app-category.productivity',
            'NSHumanReadableCopyright': 'Sidechat beta', 'CFBundleDevelopmentRegion': 'ko', 'CFBundleLocalizations': ['ko'],
            'CFBundleIconFile': 'AppIcon'}
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    # Declares Korean so the system's own menu items (About, Hide, Quit) follow the window's language.
    (app / 'Contents/Resources/ko.lproj').mkdir(parents=True)
    # The logo (scripts/render_icons.swift makes it from extension/icons/sidechat.svg).
    shutil.copy2(ROOT / 'installer/AppIcon.icns', app / 'Contents/Resources/AppIcon.icns')
    sources = sorted((ROOT / 'installer/Sources').glob('*.swift')) + [ROOT / 'host/Sources/Usage.swift', ROOT / 'host/GeneratedOrigin.swift']
    run('swiftc', '-O', '-parse-as-library', '-target', 'arm64-apple-macos26.0', '-module-cache-path', BUILD / 'module-cache',
        '-o', app / 'Contents/MacOS/Sidechat', *sources)
    host = app / 'Contents/Library/SidechatHost.app'
    shutil.copytree(BUILD / 'SidechatHost.app', host)
    for source in extension_files(ROOT / 'extension'):
        target = app / 'Contents/Resources/extension' / source.relative_to(ROOT / 'extension')
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
    sign(host, identity, 'com.sidechat.host')
    sign(app, identity)
    run('codesign', '--verify', '--deep', '--strict', app)
    return app


def build_dmg(app, version, identity):
    staging = RELEASE / 'dmg'
    shutil.rmtree(staging, ignore_errors=True)
    staging.mkdir()
    run('ditto', app, staging / 'Sidechat.app')
    (staging / 'Applications').symlink_to('/Applications')
    dmg = RELEASE / f'Sidechat-{version}.dmg'
    dmg.unlink(missing_ok=True)
    run('hdiutil', 'create', '-volname', 'Sidechat', '-srcfolder', staging, '-ov', '-format', 'UDZO', dmg)
    shutil.rmtree(staging)
    run('codesign', '--force', '--timestamp', '--sign', identity, dmg)
    return dmg


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--no-notarize', action='store_true', help='sign but skip Apple notarization')
    args = parser.parse_args()
    run(sys.executable, ROOT / 'scripts/build.py')
    version = json.loads((ROOT / 'package.json').read_text())['version']
    listing = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'], capture_output=True, text=True).stdout
    identity = release_identity(listing, os.environ.get('SIDECHAT_RELEASE_IDENTITY'))
    profile = os.environ.get('SIDECHAT_NOTARY_PROFILE', 'ping-notary')
    RELEASE.mkdir(parents=True, exist_ok=True)
    app = build_app(version, identity)
    if not args.no_notarize:
        archive = RELEASE / 'Sidechat-app.zip'
        run('ditto', '-c', '-k', '--keepParent', app, archive)
        notarize(archive, profile, staple=app)
        archive.unlink()
    dmg = build_dmg(app, version, identity)
    if not args.no_notarize:
        notarize(dmg, profile, staple=dmg)
    print('Built', dmg.relative_to(ROOT), '(notarized)' if not args.no_notarize else '(not notarized)')


if __name__ == '__main__':
    main()
