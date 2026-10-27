"""Register only Roomside's own Native Messaging host; never edit app bundles."""
import argparse
import json
import os
from pathlib import Path
import re

HOST_NAME = 'com.roomside.readonly'


def register_host(binary, origin, directory):
    binary, directory = Path(binary), Path(directory)
    if not re.fullmatch(r'chrome-extension://[a-p]{32}/', origin):
        raise ValueError('Invalid extension origin')
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise ValueError('Build the native host before registration')
    if directory.is_symlink():
        raise ValueError('Refusing a symlink host directory')
    data = {'name': HOST_NAME, 'description': 'Roomside read-only local host',
            'path': str(binary.resolve()), 'type': 'stdio', 'allowed_origins': [origin]}
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / (HOST_NAME + '.json')
    if target.is_symlink():
        raise ValueError('Refusing a symlink registration')
    try:
        fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    except FileExistsError:
        if target.is_file() and json.loads(target.read_text()) == data:
            return target
        raise FileExistsError('A different host registration already exists; nothing was replaced')
    with os.fdopen(fd, 'w') as stream:
        json.dump(data, stream, indent=2)
        stream.write('\n')
    return target


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, default=Path.home() / 'Library/Application Support/Aside/NativeMessagingHosts')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    identity = json.loads((root / 'build/identity.json').read_text())
    binary = root / 'build/RoomsideHost.app/Contents/MacOS/RoomsideHost'
    print(register_host(binary, identity['origin'], args.directory))
