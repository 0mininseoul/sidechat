import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class InstallTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('install_host', ROOT / 'scripts' / 'install_host.py')
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)

    def test_registration_is_origin_scoped_and_does_not_overwrite_other_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            binary = folder / 'RoomsideHost'
            binary.write_bytes(b'example')
            binary.chmod(0o755)
            origin = 'chrome-extension://' + 'a' * 32 + '/'
            dest = folder / 'NativeMessagingHosts'
            result = self.module.register_host(binary, origin, dest)
            data = json.loads(result.read_text())
            self.assertEqual(data['allowed_origins'], [origin])
            self.assertEqual(data['path'], str(binary.resolve()))
            data['path'] = '/not-our-host'
            result.write_text(json.dumps(data))
            with self.assertRaises(FileExistsError):
                self.module.register_host(binary, origin, dest)
            self.assertEqual(json.loads(result.read_text())['path'], '/not-our-host')

    def test_registration_rejects_missing_binary_or_non_extension_origin(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            binary = folder / 'missing'
            with self.assertRaises(ValueError):
                self.module.register_host(binary, 'https://example.com/', folder / 'hosts')
            self.assertFalse((folder / 'hosts').exists())

    def test_registration_rejects_symlink_destination(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            binary = folder / 'RoomsideHost'
            binary.write_bytes(b'x')
            binary.chmod(0o755)
            dest = folder / 'hosts'
            dest.mkdir()
            other = folder / 'unrelated.json'
            other.write_text('original')
            (dest / 'com.roomside.readonly.json').symlink_to(other)
            with self.assertRaises(ValueError):
                self.module.register_host(binary, 'chrome-extension://' + 'a' * 32 + '/', dest)
            self.assertEqual(other.read_text(), 'original')

if __name__ == '__main__':
    unittest.main()
