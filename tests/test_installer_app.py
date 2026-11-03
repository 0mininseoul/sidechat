import pathlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class InstallerLogicTests(unittest.TestCase):
    def test_installer_decisions_on_synthetic_folders(self):
        build = ROOT / 'host/.build'
        build.mkdir(exist_ok=True)
        binary = build / 'installer-tests'
        sources = sorted((ROOT / 'installer/Sources').glob('*.swift'))
        sources = [p for p in sources if p.name != 'InstallerApp.swift']
        sources += [ROOT / 'host/Sources/Usage.swift', ROOT / 'installer/tests/main.swift']
        command = ['swiftc', '-module-cache-path', str(build / 'module-cache'), '-o', str(binary)] + [str(p) for p in sources]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('installer checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
