import pathlib
import subprocess
import unittest

HOST = pathlib.Path(__file__).resolve().parents[1]


class ParserTests(unittest.TestCase):
    def test_synthetic_rows_only(self):
        build = HOST / '.build'
        build.mkdir(exist_ok=True)
        binary = build / 'parser-tests'
        sources = [p for p in sorted((HOST / 'Sources').glob('*.swift')) if p.name != 'main.swift']
        tests = sorted((HOST / 'tests').glob('*.swift')) + [HOST / 'probe/Redact.swift']
        command = ['swiftc', '-module-cache-path', str(build / 'module-cache'), '-o', str(binary)]
        command += [str(p) for p in sources + tests]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('synthetic parser checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
