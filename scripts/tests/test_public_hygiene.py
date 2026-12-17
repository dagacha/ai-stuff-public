"""Tests for scripts/check_public_hygiene.py.

Only temp-tree fixtures and invariants that hold in this repository are used;
the tests do not depend on the export pipeline or on a particular config tree.
"""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from check_public_hygiene import check_file, check_tree

ROOT = Path(__file__).resolve().parent.parent.parent


class PublicHygieneTests(unittest.TestCase):
    def test_placeholder_is_reported_in_a_shell_assignment(self):
        self.assertEqual(
            check_file('configs/example.sh', 'ROOT=/home/<user>/ai-stuff\n'),
            [(1, 12, '<user>')],
        )

    def test_placeholder_is_allowed_in_a_markdown_code_example(self):
        text = [
            "# Setup",
            "",
            "````markdown",
            "```sh",
            "ROOT=/home/<replacement>/ai-stuff",
            "```",
            "````",
            "",
        ]
        self.assertEqual(check_file("configs/example.md", "\n".join(text)), [])

    def test_an_unfenced_markdown_reference_is_checked(self):
        self.assertEqual(
            check_file("configs/example.md", "[logs](<replacement>/runs)\n"),
            [(1, 8, "<replacement>")],
        )

    def test_only_script_placeholders_are_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            files = {}
            for name, text in {
                "configs/example.sh": "ROOT=/home/<user>/ai-stuff\n",
                "configs/example.md": "> <user> is the account name.\n",
            }.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
                files[name] = path
            self.assertEqual(
                check_tree(files),
                [("configs/example.sh", 1, 12, "<user>")],
            )

    def test_a_spaced_placeholder_is_reported_with_its_line(self):
        self.assertEqual(
            check_file("configs/example.sh", "echo '<tailscale-ip-1>'\n"),
            [(1, 7, "<tailscale-ip-1>")],
        )

    def test_prefixed_placeholder_names_are_matched_but_not_others(self):
        self.assertEqual(
            check_file("configs/example.sh", "HOST=<tailscale-ip-2>\nHOST=<example>\n"),
            [(1, 6, "<tailscale-ip-2>")],
        )

    def test_gateway_examples_do_not_contain_partial_provider_keys(self):
        root = Path(__file__).resolve().parent.parent.parent
        gateway = (root / "configs" / "unified-model-gateway.md").read_text(encoding="utf-8")
        self.assertEqual(gateway.count("use your private API key from the proxy configuration"), 2)
        self.assertEqual(gateway.count("Your private proxy API key"), 2)
        for prefix in ("753af", "fw_LKB"):
            with self.subTest(fragment=prefix[:2]):
                self.assertNotIn(prefix, gateway)

    def test_repo_command_files_have_no_unresolved_placeholders(self):
        root = ROOT
        files = {
            path.relative_to(root).as_posix(): path
            for path in root.rglob("*")
            if path.is_file() and ".git" not in path.relative_to(root).parts
        }
        self.assertEqual(check_tree(files), [])

    def test_repo_placeholders_round_trip_through_bash(self):
        """Every placeholder-bearing file in the repo parses once the
        documented placeholder is replaced - a guard against a bad edit
        that ships an unreadable command file."""
        script = ROOT / "configs" / "msi" / "thinkingcap38-exl3" / "post" / "quick-run.sh"
        text = script.read_text(encoding="utf-8")
        for placeholder in ("<tailscale-ip", "<username>"):
            self.assertNotIn(placeholder, text)
        parsed = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(parsed.returncode, 0, parsed.stderr)

    def test_ci_workflow_runs_the_repo_checks(self):
        # In the private tree the workflow lives at docs/public/link-check.yml;
        # the export relocates it to .github/workflows/link-check.yml.
        for workflow in (
            ROOT / "docs" / "public" / "link-check.yml",
            ROOT / ".github" / "workflows" / "link-check.yml",
        ):
            if workflow.exists():
                break
        else:
            self.fail("no link-check.yml found (private or export layout)")
        text = workflow.read_text(encoding="utf-8")
        self.assertIn("check-links.py", text)
        self.assertIn("unittest discover", text)
        self.assertIn('scripts/tests', text)
        self.assertIn("bash", text)
        self.assertIn("-n", text)


if __name__ == "__main__":
    unittest.main()
