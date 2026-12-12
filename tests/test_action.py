#!/usr/bin/env python3
"""End-to-end self-tests for scripts/run-verdictui.sh and action.yml."""

from __future__ import annotations

import json
import os
import socketserver
import stat
import subprocess
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "run-verdictui.sh"
ACTION_YML = ROOT / "action.yml"


class _FastHTTPServer(HTTPServer):
    allow_reuse_address = True

    def server_bind(self) -> None:
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = str(host)
        self.server_port = int(port)


class VerdictUIActionTests(unittest.TestCase):
    def _make_stub_env(
        self, tmp: Path, report: dict, log_path: Path, *, supports_multi_out: bool = False
    ) -> dict[str, str]:
        bin_dir = tmp / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        report_file = tmp / "report.json"
        report_file.write_text(json.dumps(report), encoding="utf-8")

        uname_stub = bin_dir / "uname"
        uname_stub.write_text("#!/usr/bin/env bash\necho Darwin\n", encoding="utf-8")
        uname_stub.chmod(0o755)

        help_flags = "--format --output --filter --sarif-out --junit-out" if supports_multi_out else "--format --output --filter"
        verdictui_stub = bin_dir / "verdictui"
        verdictui_stub.write_text(
            f"""#!/usr/bin/env bash
set -euo pipefail
if [ "${{1:-}}" = "check" ] && [ "${{2:-}}" = "--help" ]; then
  echo "USAGE: verdictui check {help_flags}"
  exit 0
fi
printf '%s\\n' "$*" >> "{log_path}"
if [ "${{1:-}}" = "--version" ]; then
  echo "1.4.3"
  exit 0
fi
if [ "${{1:-}}" = "licence" ]; then
  if [ "${{2:-}}" = "activate" ]; then
    cat >/dev/null
  fi
  echo '{{"status":"active"}}'
  exit 0
fi
cat "{report_file}"
exit 0
""",
            encoding="utf-8",
        )
        verdictui_stub.chmod(stat.S_IRWXU)

        env = dict(os.environ)
        env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"
        return env

    def test_action_yml_exposes_auto_trial_and_bash_syntax_passes(self) -> None:
        proc = subprocess.run(
            ["bash", "-n", str(SCRIPT)], capture_output=True, text=True, check=False
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        yml = ACTION_YML.read_text(encoding="utf-8")
        self.assertIn("auto-trial:", yml)
        self.assertIn("INPUT_AUTO_TRIAL: ${{ inputs.auto-trial }}", yml)

    def test_zero_rules_checked_renders_zero_not_em_dash(self) -> None:
        with tempfile.TemporaryDirectory() as raw_tmp:
            tmp = Path(raw_tmp)
            log_path = tmp / "invocations.log"
            summary_path = tmp / "step_summary.md"
            output_path = tmp / "github_output.txt"
            report = {
                "targets": [
                    {
                        "name": "zero-rule-surface",
                        "surface": "web",
                        "status": "PASS",
                        "rulesChecked": 0,
                        "findings": [],
                    },
                    {
                        "name": "nested-zero-surface",
                        "surface": "swiftui",
                        "verdict": {
                            "status": "PASS",
                            "rulesChecked": 0,
                            "findings": [],
                        },
                    },
                    {
                        "name": "unknown-rule-surface",
                        "surface": "appkit",
                        "status": "PASS",
                        "findings": [],
                    },
                ]
            }
            env = self._make_stub_env(tmp, report, log_path)
            env["GITHUB_STEP_SUMMARY"] = str(summary_path)
            env["GITHUB_OUTPUT"] = str(output_path)
            env["INPUT_WORKING_DIRECTORY"] = str(tmp)
            env["INPUT_ARGS"] = "check"

            proc = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

            md = summary_path.read_text(encoding="utf-8")
            self.assertIn("| `zero-rule-surface` (`web`) | **PASS** | 0 | 0 |", md)
            self.assertIn(
                "| `nested-zero-surface` (`swiftui`) | **PASS** | 0 | 0 |", md
            )
            self.assertIn(
                "| `unknown-rule-surface` (`appkit`) | **PASS** | — | 0 |", md
            )

    def test_sticky_pr_comment_paginates_beyond_first_100_comments(self) -> None:
        state: dict[str, list] = {"gets": [], "patches": [], "posts": []}
        pages = {
            1: [{"id": i, "body": f"comment {i}"} for i in range(1, 101)],
            2: [{"id": i, "body": f"comment {i}"} for i in range(101, 201)],
            3: [
                {"id": 201, "body": "comment 201"},
                {"id": 202, "body": "<!-- verdictui-action-verdict -->\nold body"},
            ],
        }

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, fmt: str, *args: object) -> None:
                return

            def do_GET(self) -> None:  # noqa: N802
                parsed = urllib.parse.urlparse(self.path)
                qs = urllib.parse.parse_qs(parsed.query)
                page = int(qs.get("page", ["1"])[0])
                state["gets"].append((parsed.path, page))
                payload = json.dumps(pages.get(page, [])).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(payload)

            def do_PATCH(self) -> None:  # noqa: N802
                length = int(self.headers.get("Content-Length", "0"))
                body = json.loads(self.rfile.read(length).decode("utf-8"))
                state["patches"].append((self.path, body["body"]))
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"{}")

            def do_POST(self) -> None:  # noqa: N802
                length = int(self.headers.get("Content-Length", "0"))
                body = json.loads(self.rfile.read(length).decode("utf-8"))
                state["posts"].append((self.path, body["body"]))
                self.send_response(201)
                self.end_headers()
                self.wfile.write(b"{}")

        server = _FastHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with tempfile.TemporaryDirectory() as raw_tmp:
                tmp = Path(raw_tmp)
                log_path = tmp / "invocations.log"
                event_path = tmp / "event.json"
                event_path.write_text(
                    json.dumps({"pull_request": {"number": 42}}), encoding="utf-8"
                )

                env = self._make_stub_env(tmp, {"targets": []}, log_path)
                env["INPUT_WORKING_DIRECTORY"] = str(tmp)
                env["INPUT_POST_PR_COMMENT"] = "true"
                env["INPUT_GITHUB_TOKEN"] = "ghs_test_token"
                env["INPUT_AUTO_TRIAL"] = "true"
                env["GITHUB_EVENT_NAME"] = "pull_request"
                env["GITHUB_EVENT_PATH"] = str(event_path)
                env["GITHUB_REPOSITORY"] = "vohux-dev/verdictui-action"
                env["GITHUB_API_URL"] = f"http://127.0.0.1:{server.server_port}"

                proc = subprocess.run(
                    ["bash", str(SCRIPT)],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)

                self.assertEqual(
                    [p for _, p in state["gets"]],
                    [1, 2, 3],
                    f"expected pagination through page 3, got {state['gets']}",
                )
                self.assertEqual(len(state["posts"]), 0)
                self.assertEqual(len(state["patches"]), 1)
                self.assertEqual(
                    state["patches"][0][0],
                    "/repos/vohux-dev/verdictui-action/issues/comments/202",
                )
                self.assertIn(
                    "<!-- verdictui-action-verdict -->", state["patches"][0][1]
                )

                invocations = log_path.read_text(encoding="utf-8").splitlines()
                self.assertIn("licence trial", invocations)
        finally:
            server.shutdown()
            server.server_close()

    def test_sarif_file_filter_and_outputs(self) -> None:
        with tempfile.TemporaryDirectory() as raw_tmp:
            tmp = Path(raw_tmp)
            app_dir = tmp / "apps" / "macos"
            app_dir.mkdir(parents=True)
            log_path = tmp / "invocations.log"
            output_path = tmp / "github_output.txt"
            summary_path = tmp / "step_summary.md"

            env = self._make_stub_env(tmp, {"status": "pass", "checks": []}, log_path)
            env["GITHUB_OUTPUT"] = str(output_path)
            env["GITHUB_STEP_SUMMARY"] = str(summary_path)
            env["INPUT_WORKING_DIRECTORY"] = str(app_dir)
            env["INPUT_ARGS"] = "check"
            env["INPUT_FILTER"] = "dashboard"
            env["INPUT_SARIF_FILE"] = "verdictui.sarif"

            proc = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            invocations = log_path.read_text(encoding="utf-8").splitlines()
            self.assertIn(
                "check --filter dashboard --format sarif --output verdictui.sarif",
                invocations,
            )
            outputs = output_path.read_text(encoding="utf-8")
            self.assertIn("verdict=PASS\n", outputs)
            self.assertIn(f"sarif-file={app_dir}/verdictui.sarif\n", outputs)

    def test_junit_and_multi_report_outputs_in_single_pass(self) -> None:
        with tempfile.TemporaryDirectory() as raw_tmp:
            tmp = Path(raw_tmp)
            log_path = tmp / "invocations.log"
            output_path = tmp / "github_output.txt"
            env = self._make_stub_env(
                tmp,
                {"status": "pass", "checks": [{"name": "home", "status": "pass"}]},
                log_path,
            )
            env["GITHUB_OUTPUT"] = str(output_path)
            env["INPUT_WORKING_DIRECTORY"] = str(tmp)
            env["INPUT_ARGS"] = "check"
            env["INPUT_JUNIT_FILE"] = "verdictui-junit.xml"

            proc = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            invocations = log_path.read_text(encoding="utf-8").splitlines()
            self.assertIn(
                "check --format junit --output verdictui-junit.xml", invocations
            )
            self.assertIn(
                f"junit-file={tmp}/verdictui-junit.xml\n",
                output_path.read_text(encoding="utf-8"),
            )

            # Simultaneous sarif-file + junit-file + output-file on 1.4.3 fallback CLI:
            log_path.write_text("", encoding="utf-8")
            output_path.write_text("", encoding="utf-8")
            env["INPUT_SARIF_FILE"] = "verdictui.sarif"
            env["INPUT_OUTPUT_FILE"] = "verdictui-report.json"
            proc_multi_fallback = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_multi_fallback.returncode, 0, proc_multi_fallback.stderr)
            self.assertIn(
                "check --format sarif --output verdictui.sarif",
                log_path.read_text(encoding="utf-8").splitlines(),
            )
            self.assertTrue((tmp / "verdictui-junit.xml").is_file())
            self.assertIn('<testcase name="home"', (tmp / "verdictui-junit.xml").read_text(encoding="utf-8"))
            self.assertTrue((tmp / "verdictui-report.json").is_file())
            multi_outputs = output_path.read_text(encoding="utf-8")
            self.assertIn(f"sarif-file={tmp}/verdictui.sarif\n", multi_outputs)
            self.assertIn(f"junit-file={tmp}/verdictui-junit.xml\n", multi_outputs)
            self.assertIn(f"output-file={tmp}/verdictui-report.json\n", multi_outputs)

        # Simultaneous sarif-file + junit-file + output-file on >= 1.4.4 CLI with native --sarif-out/--junit-out:
        with tempfile.TemporaryDirectory() as raw_tmp2:
            tmp2 = Path(raw_tmp2)
            log_path2 = tmp2 / "invocations.log"
            output_path2 = tmp2 / "github_output.txt"
            env2 = self._make_stub_env(
                tmp2,
                {"status": "pass", "checks": [{"name": "home", "status": "pass"}]},
                log_path2,
                supports_multi_out=True,
            )
            env2["GITHUB_OUTPUT"] = str(output_path2)
            env2["INPUT_WORKING_DIRECTORY"] = str(tmp2)
            env2["INPUT_ARGS"] = "check"
            env2["INPUT_SARIF_FILE"] = "verdictui.sarif"
            env2["INPUT_JUNIT_FILE"] = "verdictui-junit.xml"
            env2["INPUT_OUTPUT_FILE"] = "verdictui.md"
            env2["INPUT_FORMAT"] = "markdown"

            proc_native = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env2,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_native.returncode, 0, proc_native.stderr)
            self.assertIn(
                "check --sarif-out verdictui.sarif --junit-out verdictui-junit.xml --format markdown --output verdictui.md",
                log_path2.read_text(encoding="utf-8").splitlines(),
            )

    def test_action_yml_exposes_sarif_junit_filter_format_and_output(self) -> None:
        yml = ACTION_YML.read_text(encoding="utf-8")
        for key in ("format:", "filter:", "sarif-file:", "junit-file:", "output-file:", "annotate:", "findings-count:"):
            self.assertIn(key, yml)
        proc = subprocess.run(
            ["bash", "-n", str(SCRIPT)], capture_output=True, text=True, check=False
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_inline_github_annotations_latency_table_and_pr_summary_marker(self) -> None:
        with tempfile.TemporaryDirectory() as raw_tmp:
            tmp = Path(raw_tmp)
            (tmp / ".verdictui").mkdir(parents=True)
            (tmp / ".verdictui" / "checks.json").write_text('{"checks":[]}', encoding="utf-8")
            log_path = tmp / "invocations.log"
            output_path = tmp / "github_output.txt"
            summary_path = tmp / "step_summary.md"

            report = {
                "status": "fail",
                "checks": [
                    {
                        "name": "checkout-sheet",
                        "kind": "simulator",
                        "status": "fail",
                        "elapsedMs": 142.4,
                        "rulesChecked": 12,
                        "verdict": {
                            "status": "fail",
                            "findings": [
                                {
                                    "rule": "low-contrast",
                                    "severity": "error",
                                    "nodeID": "root/button[0]",
                                    "file": "Sources/CheckoutView.swift",
                                    "line": 88,
                                    "message": "Contrast 2.41 < 4.50 WCAG AA",
                                },
                                {
                                    "rule": "tap-target",
                                    "severity": "warning",
                                    "nodeID": "root/button[1]",
                                    "message": "Height 34pt < 44pt",
                                },
                            ],
                        },
                    }
                ],
            }
            env = self._make_stub_env(tmp, report, log_path)
            # Make verdictui exit 1 for UI failure
            verdictui_stub = tmp / "bin" / "verdictui"
            verdictui_stub.write_text(
                verdictui_stub.read_text(encoding="utf-8").replace("cat \"", "cat \"").replace("exit 0\n\"\"\"", "exit 1\n\"\"\""),
                encoding="utf-8",
            )
            raw_stub = verdictui_stub.read_text(encoding="utf-8")
            verdictui_stub.write_text(
                raw_stub[: raw_stub.rfind("exit 0")] + "exit 1\n",
                encoding="utf-8",
            )
            env["GITHUB_OUTPUT"] = str(output_path)
            env["GITHUB_STEP_SUMMARY"] = str(summary_path)
            env["INPUT_WORKING_DIRECTORY"] = str(tmp)
            env["INPUT_ARGS"] = "check"

            proc = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 1)
            self.assertIn(
                "::error title=VerdictUI low-contrast (checkout-sheet),file=Sources/CheckoutView.swift,line=88::[root/button[0]] Contrast 2.41 < 4.50 WCAG AA",
                proc.stdout,
            )
            self.assertIn(
                "::warning title=VerdictUI tap-target (checkout-sheet),file=.verdictui/checks.json::[root/button[1]] Height 34pt < 44pt",
                proc.stdout,
            )
            outputs = output_path.read_text(encoding="utf-8")
            self.assertIn("verdict=FAIL\n", outputs)
            self.assertIn("findings-count=2\n", outputs)

            md = summary_path.read_text(encoding="utf-8")
            self.assertIn("<!-- verdictui-pr-summary -->", md)
            self.assertIn("| **Latency** |", md)
            self.assertIn("| `checkout-sheet` (`simulator`) | **FAIL** | 142 ms | 12 | 2 |", md)

            # Verify annotate=false suppresses per-finding annotations
            env["INPUT_ANNOTATE"] = "false"
            proc_quiet = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_quiet.returncode, 1)
            self.assertNotIn("file=Sources/CheckoutView.swift,line=88", proc_quiet.stdout)

    def test_matrix_and_svg_badge_generation(self) -> None:
        with tempfile.TemporaryDirectory() as raw_tmp:
            tmp = Path(raw_tmp)
            log_path = tmp / "invocations.log"
            output_path = tmp / "github_output.txt"
            summary_path = tmp / "step_summary.md"
            env = self._make_stub_env(
                tmp,
                {"status": "pass", "checks": [{"name": "home@desktop-light", "status": "pass"}]},
                log_path,
                supports_multi_out=True,
            )
            env["GITHUB_OUTPUT"] = str(output_path)
            env["GITHUB_STEP_SUMMARY"] = str(summary_path)
            env["INPUT_WORKING_DIRECTORY"] = str(tmp)
            env["INPUT_ARGS"] = "check"
            env["INPUT_MATRIX"] = "four-viewport"
            env["INPUT_BADGE_FILE"] = ".verdictui/badge.svg"

            proc = subprocess.run(
                ["bash", str(SCRIPT)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn(
                "check --matrix --matrix-preset four-viewport",
                log_path.read_text(encoding="utf-8").splitlines(),
            )
            badge_svg = (tmp / ".verdictui" / "badge.svg").read_text(encoding="utf-8")
            self.assertIn("Verified by VerdictUI", badge_svg)
            self.assertIn(">PASS<", badge_svg)
            outputs = output_path.read_text(encoding="utf-8")
            self.assertIn(f"badge-file={tmp}/.verdictui/badge.svg\n", outputs)
            self.assertIn("badge-markdown=[![Verified by VerdictUI]", outputs)
            summary_md = summary_path.read_text(encoding="utf-8")
            self.assertIn("Add the <b>Verified by VerdictUI</b> badge", summary_md)

    def test_reduced_motion_parity_baseline_diff_and_patch_suggestions_in_summary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp_str:
            tmp = Path(tmp_str)
            output_path = tmp / "github_output.txt"
            summary_path = tmp / "step_summary.md"
            log_path = tmp / "calls.log"
            payload = {
                "status": "fail",
                "checks": [
                    {"name": "hero@default-motion", "status": "pass"},
                    {
                        "name": "hero@reduced-motion",
                        "status": "fail",
                        "baseline": {"matched": False, "status": "drifted"},
                        "delta": {"added": [], "removed": [], "changed": [{"id": "hero"}]},
                        "findings": [
                            {
                                "rule": "reduced-motion",
                                "severity": "error",
                                "nodeID": "hero",
                                "message": "Animation still active under reduced-motion",
                                "suggestion": "Disable transform when prefers-reduced-motion: reduce",
                            }
                        ],
                    },
                ],
                "patchSuggestions": [
                    {
                        "nodeID": "hero",
                        "rule": "reduced-motion",
                        "swiftUISnippet": ".animation(reduceMotion ? nil : .default, value: state)",
                        "webSnippet": "@media (prefers-reduced-motion: reduce) { .hero { animation: none; } }",
                    }
                ],
            }
            env = self._make_stub_env(tmp, payload, log_path, supports_multi_out=True)
            env["GITHUB_OUTPUT"] = str(output_path)
            env["GITHUB_STEP_SUMMARY"] = str(summary_path)
            env["INPUT_WORKING_DIRECTORY"] = str(tmp)
            env["INPUT_ARGS"] = "check"

            proc = subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, check=False)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            summary_md = summary_path.read_text(encoding="utf-8")
            self.assertIn("#### Reduced-Motion Parity", summary_md)
            self.assertIn("| `hero` | **PASS** | **FAIL** | Diverged |", summary_md)
            self.assertIn("#### Baseline & Semantic Diff", summary_md)
            self.assertIn("| `hero@reduced-motion` | drifted | +0 | -0 | ~1 |", summary_md)
            self.assertIn("patch[swiftui] (reduced-motion @ hero):", summary_md)
            self.assertIn("patch[web/css] (reduced-motion @ hero):", summary_md)


if __name__ == "__main__":
    unittest.main()
