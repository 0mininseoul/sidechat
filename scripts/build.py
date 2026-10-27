"""Build the project in its own build directory, without changing installed apps."""
from pathlib import Path
import json
import os
import plistlib
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
BUILD.mkdir(exist_ok=True)
identity = json.loads((BUILD / 'identity.json').read_text())
manifest_path = ROOT / 'extension/manifest.json'
manifest = json.loads(manifest_path.read_text())
manifest['key'] = identity['key']
manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
(ROOT / 'host/GeneratedOrigin.swift').write_text('let allowedExtensionOrigin = ' + json.dumps(identity['origin']) + '\n')
bundle = BUILD / 'RoomsideHost.app'
macos = bundle / 'Contents/MacOS'
macos.mkdir(parents=True, exist_ok=True)
info = {'CFBundleIdentifier': 'com.roomside.readonly.host', 'CFBundleName': 'RoomsideHost',
        'CFBundleDisplayName': 'Sidechat 읽기 전용 보조 앱', 'CFBundleExecutable': 'RoomsideHost',
        'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '0.1.1',
        'CFBundleVersion': '1', 'LSUIElement': True, 'LSMinimumSystemVersion': '13.0',
        'NSHumanReadableCopyright': 'Roomside local prototype'}
(bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
cache = BUILD / 'module-cache'
cache.mkdir(exist_ok=True)
sources = sorted((ROOT / 'host/Sources').glob('*.swift'))
if not sources:
    raise SystemExit('Native host sources not ready')
command = ['swiftc', '-O', '-module-cache-path', str(cache), '-o', str(macos / 'RoomsideHost')]
command += [str(p) for p in sources] + [str(ROOT / 'host/GeneratedOrigin.swift')]
subprocess.run(command, cwd=ROOT, check=True)
subprocess.run(['codesign', '--force', '--sign', '-', '--identifier', 'com.roomside.readonly.host', str(bundle)], check=True)
print('Built Sidechat host and extension:', identity['extensionId'])
