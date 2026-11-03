"""Build the project in its own build directory, without changing installed apps."""
from pathlib import Path
import json
import os
import plistlib
import subprocess

from signing import signing_identity

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
BUILD.mkdir(exist_ok=True)
identity = json.loads((BUILD / 'identity.json').read_text())
manifest_path = ROOT / 'extension/manifest.json'
manifest = json.loads(manifest_path.read_text())
manifest['key'] = identity['key']
manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
version = json.loads((ROOT / 'package.json').read_text())['version']
origins = [identity['origin']] + identity.get('extraOrigins', [])
# The usage receiver (spec 7.10); without the file the host never sends.
endpoint_file = ROOT / 'usage/endpoint.txt'
endpoint = endpoint_file.read_text().strip() if endpoint_file.exists() else ''
(ROOT / 'host/GeneratedOrigin.swift').write_text(
    'let allowedExtensionOrigins = ' + json.dumps(origins) + '\nlet hostVersion = ' + json.dumps(version)
    + '\nlet usageEndpoint = ' + json.dumps(endpoint) + '\n')
bundle = BUILD / 'SidechatHost.app'
macos = bundle / 'Contents/MacOS'
macos.mkdir(parents=True, exist_ok=True)
info = {'CFBundleIdentifier': 'com.sidechat.host', 'CFBundleName': 'SidechatHost',
        'CFBundleDisplayName': 'Sidechat 보조 앱', 'CFBundleExecutable': 'SidechatHost',
        'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': version,
        'CFBundleVersion': '1', 'LSUIElement': True, 'LSMinimumSystemVersion': '13.0',
        'NSHumanReadableCopyright': 'Sidechat local prototype'}
(bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
cache = BUILD / 'module-cache'
cache.mkdir(exist_ok=True)
sources = sorted((ROOT / 'host/Sources').glob('*.swift'))
if not sources:
    raise SystemExit('Native host sources not ready')
command = ['swiftc', '-O', '-module-cache-path', str(cache), '-o', str(macos / 'SidechatHost')]
command += [str(p) for p in sources] + [str(ROOT / 'host/GeneratedOrigin.swift')]
subprocess.run(command, cwd=ROOT, check=True)
listing = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'], capture_output=True, text=True).stdout
sign_as = signing_identity(listing, os.environ.get('SIDECHAT_CODESIGN_IDENTITY'))
subprocess.run(['codesign', '--force', '--sign', sign_as, '--identifier', 'com.sidechat.host', str(bundle)], check=True)
print('Signed native host', 'ad hoc' if sign_as == '-' else 'with a development certificate')
print('Built Sidechat host and extension:', identity['extensionId'])
