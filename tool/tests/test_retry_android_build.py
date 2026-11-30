import os
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / 'retry_android_build.sh'


class RetryAndroidBuildTest(unittest.TestCase):
    def run_scenario(self, scenario):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            command = root / 'build'
            command.write_text(
                '#!/usr/bin/env python3\n'
                'import os, pathlib, sys\n'
                'p = pathlib.Path(os.environ["RETRY_TEST_COUNT"])\n'
                'n = int(p.read_text()) + 1 if p.exists() else 1\n'
                'p.write_text(str(n))\n'
                'mode = os.environ["RETRY_TEST_SCENARIO"]\n'
                'if mode == "rate_then_ok" and n < 3:\n'
                ' print("Received status code 429: Too Many Requests"); sys.exit(7)\n'
                'if mode == "rate_always":\n'
                ' print("HTTP 429"); sys.exit(8)\n'
                'if mode == "compile_error":\n'
                ' print("Error: invalid Dart code"); sys.exit(9)\n'
                'print("build complete")\n',
                encoding='utf-8',
            )
            command.chmod(0o755)
            sleep = root / 'sleep'
            sleep.write_text('#!/bin/sh\nprintf "%s\\n" "$1" >> "$RETRY_TEST_SLEEPS"\n')
            sleep.chmod(0o755)
            env = os.environ.copy()
            env.update(
                PATH=f'{root}{os.pathsep}{env["PATH"]}',
                RETRY_TEST_COUNT=str(root / 'count'),
                RETRY_TEST_SLEEPS=str(root / 'sleeps'),
                RETRY_TEST_SCENARIO=scenario,
                RUNNER_TEMP=str(root),
            )
            result = subprocess.run(
                ['bash', str(SCRIPT), str(command)],
                capture_output=True,
                text=True,
                env=env,
                check=False,
            )
            count = int((root / 'count').read_text())
            waits = (root / 'sleeps').read_text().splitlines() if (root / 'sleeps').exists() else []
            self.assertEqual(list(root.glob('dailynotes-build.*')), [])
            return result, count, waits

    def test_success_does_not_retry(self):
        result, count, waits = self.run_scenario('ok')
        self.assertEqual((result.returncode, count, waits), (0, 1, []))

    def test_rate_limit_retries_with_delays(self):
        result, count, waits = self.run_scenario('rate_then_ok')
        self.assertEqual((result.returncode, count, waits), (0, 3, ['10', '30']))

    def test_rate_limit_stops_after_four_attempts(self):
        result, count, waits = self.run_scenario('rate_always')
        self.assertEqual((result.returncode, count, waits), (8, 4, ['10', '30', '60']))

    def test_compiler_failure_is_not_retried(self):
        result, count, waits = self.run_scenario('compile_error')
        self.assertEqual((result.returncode, count, waits), (9, 1, []))


if __name__ == '__main__':
    unittest.main()
