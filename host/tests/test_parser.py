import pathlib
import subprocess
import unittest

HOST = pathlib.Path(__file__).resolve().parents[1]


class ParserTests(unittest.TestCase):
    def test_synthetic_rows_only(self):
        build = HOST / '.build'
        build.mkdir(exist_ok=True)
        binary = build / 'parser-tests'
        command = ['swiftc', '-module-cache-path', str(build / 'module-cache'), '-o', str(binary),
                   str(HOST / 'Sources/Protocol.swift'), str(HOST / 'Sources/ChatParser.swift'),
                   str(HOST / 'tests/ParserTests.swift'),
                   str(HOST / 'probe/Redact.swift'), str(HOST / 'tests/RedactTests.swift')]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('synthetic parser checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
