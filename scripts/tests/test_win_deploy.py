import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HELPER = ROOT / "configs" / "msi" / "win-deploy.sh"


def run(env_value, allow_missing=False):
    import os
    env = dict(os.environ)
    if env_value is None:
        env.pop("WIN_DEPLOY", None)
    else:
        env["WIN_DEPLOY"] = env_value
    # The helper exits the caller process on validation failure, so this is
    # always run in a fresh bash.
    return subprocess.run(
        ["bash", "-c", f"source {HELPER} && echo resolved=$WIN_DEPLOY"],
        capture_output=True, text=True, env=env,
    )


class WinDeployTests(unittest.TestCase):
    def test_unset_win_deploy_fails_with_guidance(self):
        proc = run(None)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("set WIN_DEPLOY", proc.stderr)

    def test_relative_path_is_rejected(self):
        proc = run("c/Users/example")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("absolute WSL path", proc.stderr)

    def test_missing_directory_is_rejected(self):
        proc = run("/definitely/not/a/real/directory")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("not an existing directory", proc.stderr)

    def test_absolute_existing_path_is_normalized(self):
        proc = run("/tmp/..")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("resolved=/", proc.stdout)

    def test_path_with_dot_components_is_resolved(self):
        import tempfile
        from pathlib import Path as P
        with tempfile.TemporaryDirectory() as d:
            nested = P(d) / "nested"
            nested.mkdir()
            proc = run(f"{nested}/..")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn(f"resolved={d}", proc.stdout)

    def test_trailing_slash_is_normalized(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            proc = run(f"{d}/")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn(f"resolved={d}", proc.stdout)


if __name__ == "__main__":
    unittest.main()
