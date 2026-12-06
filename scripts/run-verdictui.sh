#!/usr/bin/env bash
set -euo pipefail

VERSION="${INPUT_VERSION:-1.4.0}"
WORKDIR="${INPUT_WORKING_DIRECTORY:-.}"
ARGS="${INPUT_ARGS:-check}"
FAIL_ON_UNAVAILABLE="${INPUT_FAIL_ON_UNAVAILABLE:-false}"
RAW_KEY="${INPUT_LICENCE_KEY:-}"

# Mask raw and trimmed licence keys immediately so they never leak in logs.
if [ -n "$RAW_KEY" ]; then
  printf '::add-mask::%s\n' "$RAW_KEY"
fi
TRIMMED_KEY="$(printf '%s' "$RAW_KEY" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
if [ -n "$TRIMMED_KEY" ] && [ "$TRIMMED_KEY" != "$RAW_KEY" ]; then
  printf '::add-mask::%s\n' "$TRIMMED_KEY"
fi

is_truthy() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    true|1|yes|on) return 0 ;;
    *) return 1 ;;
  esac
}

write_outputs() {
  local code="$1"
  local verdict="$2"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      printf 'exit-code=%s\n' "$code"
      printf 'verdict=%s\n' "$verdict"
    } >> "$GITHUB_OUTPUT"
  fi
}

write_summary() {
  local verdict="$1"
  local code="$2"
  local cli_version="$3"
  local json_file="$4"
  local note="${5:-}"

  [ -n "${GITHUB_STEP_SUMMARY:-}" ] || return 0

  SUMMARY_VERDICT="$verdict" \
  SUMMARY_EXIT_CODE="$code" \
  SUMMARY_CLI_VERSION="$cli_version" \
  SUMMARY_ARGS="$ARGS" \
  SUMMARY_WORKDIR="$WORKDIR" \
  SUMMARY_JSON_FILE="$json_file" \
  SUMMARY_NOTE="$note" \
  /usr/bin/python3 - <<'PY' >> "$GITHUB_STEP_SUMMARY"
import json
import os

verdict = os.environ["SUMMARY_VERDICT"]
exit_code = os.environ["SUMMARY_EXIT_CODE"]
cli_version = os.environ["SUMMARY_CLI_VERSION"] or "n/a"
args = os.environ["SUMMARY_ARGS"]
workdir = os.environ["SUMMARY_WORKDIR"]
json_file = os.environ["SUMMARY_JSON_FILE"]
note = os.environ.get("SUMMARY_NOTE", "").strip()

icon = {"PASS": "✅", "FAIL": "❌", "UNAVAILABLE": "⚠️"}.get(verdict, "ℹ️")
lines = [
    f"### {icon} VerdictUI Verification — `{verdict}`",
    "",
    "| Field | Value |",
    "| :--- | :--- |",
    f"| **Verdict** | **{verdict}** |",
    f"| **Exit Code** | `{exit_code}` |",
    f"| **Command** | `verdictui {args}` |",
    f"| **Working Directory** | `{workdir}` |",
    f"| **CLI Version** | `{cli_version}` |",
    "",
]

if note:
    lines.extend([f"> {note}", ""])

data = None
if json_file and os.path.isfile(json_file):
    try:
        with open(json_file, "r", encoding="utf-8") as fh:
            raw = fh.read().strip()
        if raw:
            data = json.loads(raw)
    except Exception:
        data = None

def clean_cell(val: object) -> str:
    text = str(val if val is not None else "").replace("\n", " ").replace("|", "\\|").strip()
    return text[:200] + ("…" if len(text) > 200 else "")

if isinstance(data, dict):
    if data.get("error") or data.get("detail"):
        err = clean_cell(data.get("error") or "")
        detail = clean_cell(data.get("detail") or "")
        if err and detail:
            lines.extend([f"**Reason (`{err}`):** {detail}", ""])
        else:
            lines.extend([f"**Reason:** {err or detail}", ""])

    targets = data.get("targets") or data.get("checks") or data.get("results")
    if isinstance(targets, list) and targets:
        lines.extend([
            "#### Target Verdicts",
            "",
            "| Target | Surface | Verdict | Findings |",
            "| :--- | :--- | :--- | ---: |",
        ])
        for item in targets[:25]:
            if not isinstance(item, dict):
                continue
            name = clean_cell(item.get("name") or item.get("id") or item.get("scenario") or item.get("target") or "target")
            surface = clean_cell(item.get("surface") or item.get("kind") or "ui")
            t_verdict = clean_cell(item.get("verdict") or ("PASS" if item.get("passed") is True else ("FAIL" if item.get("passed") is False else verdict)))
            f_list = item.get("findings")
            f_count = len(f_list) if isinstance(f_list, list) else int(item.get("findingCount", 0) or 0)
            lines.append(f"| `{name}` | `{surface}` | **{t_verdict}** | {f_count} |")
        lines.append("")

    findings = []
    if isinstance(data.get("findings"), list):
        findings.extend(data["findings"])
    if isinstance(targets, list):
        for item in targets:
            if isinstance(item, dict) and isinstance(item.get("findings"), list):
                for f in item["findings"]:
                    if isinstance(f, dict):
                        enriched = dict(f)
                        enriched.setdefault("_target", item.get("name") or item.get("id") or "")
                        findings.append(enriched)

    if findings:
        lines.extend([
            "#### Cited Findings",
            "",
            "| Rule | Node ID | Message |",
            "| :--- | :--- | :--- |",
        ])
        for f in findings[:25]:
            if not isinstance(f, dict):
                continue
            rule = clean_cell(f.get("rule") or f.get("code") or "rule")
            node = clean_cell(f.get("nodeID") or f.get("node_id") or f.get("nodePath") or f.get("node") or "root")
            msg = clean_cell(f.get("message") or f.get("summary") or f.get("detail") or "")
            lines.append(f"| `{rule}` | `{node}` | {msg} |")
        lines.append("")

lines.extend([
    "---",
    "[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui) — Deterministic SwiftUI, AppKit & Web UI verification by [Vohux Inc.](https://vohux.com/verdictui)",
    "",
])

print("\n".join(lines))
PY
}

finish_unavailable() {
  local reason="$1"
  local cli_ver="${2:-unavailable}"
  local json_path="${3:-}"
  write_outputs "2" "UNAVAILABLE"
  write_summary "UNAVAILABLE" "2" "$cli_ver" "$json_path" "$reason"
  if is_truthy "$FAIL_ON_UNAVAILABLE"; then
    printf '::error::%s\n' "$reason"
    exit 2
  else
    printf '::warning::%s (continuing because fail-on-unavailable is false)\n' "$reason"
    exit 0
  fi
}

if [ "$(uname -s)" != "Darwin" ]; then
  finish_unavailable "VerdictUI requires a macOS GitHub Actions runner (e.g. runs-on: macos-15); current OS is $(uname -s)."
fi

if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?$'; then
  printf '::error::Invalid VerdictUI version string: %s\n' "$VERSION"
  exit 2
fi

install_or_cache_verdictui() {
  if command -v verdictui >/dev/null 2>&1; then
    return 0
  fi

  local cache_base="${RUNNER_TOOL_CACHE:-$HOME/.cache/verdictui-toolcache}"
  local tool_bin="${cache_base}/verdictui/${VERSION}/universal/bin"

  if [ ! -x "${tool_bin}/verdictui" ]; then
    local tmp_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/verdictui-action.XXXXXX")"
    local archive="${tmp_dir}/verdictui-${VERSION}-macos-universal.zip"
    local url="https://downloads.vohux.com/verdictui/verdictui-${VERSION}-macos-universal.zip"

    printf 'Downloading VerdictUI %s from %s ...\n' "$VERSION" "$url" >&2
    if ! /usr/bin/curl -fsSL "$url" -o "$archive"; then
      rm -rf "$tmp_dir"
      return 1
    fi

    # Verify SHA-256 when downloading the current release advertised in latest.json.
    local meta="${tmp_dir}/latest.json"
    if /usr/bin/curl -fsSL "https://downloads.vohux.com/verdictui/latest.json" -o "$meta" 2>/dev/null; then
      local expected_sha
      expected_sha="$(/usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["sha256"] if d.get("version")==sys.argv[2] else "")' "$meta" "$VERSION" 2>/dev/null || true)"
      if [ -n "$expected_sha" ]; then
        local actual_sha
        actual_sha="$(/usr/bin/shasum -a 256 "$archive" | /usr/bin/awk '{print $1}')"
        if [ "$actual_sha" != "$expected_sha" ]; then
          printf '::error::SHA-256 mismatch for VerdictUI %s (%s != %s)\n' "$VERSION" "$actual_sha" "$expected_sha" >&2
          rm -rf "$tmp_dir"
          return 1
        fi
      fi
    fi

    /usr/bin/ditto -x -k "$archive" "${tmp_dir}/unpacked"
    local extracted_bin extracted_helper
    extracted_bin="$(/usr/bin/find "${tmp_dir}/unpacked" -type f -name verdictui | /usr/bin/head -n 1)"
    extracted_helper="$(/usr/bin/find "${tmp_dir}/unpacked" -type f -name verdictui-discover | /usr/bin/head -n 1 || true)"

    if [ -z "$extracted_bin" ]; then
      printf '::error::Downloaded archive did not contain verdictui binary\n' >&2
      rm -rf "$tmp_dir"
      return 1
    fi

    for candidate in "$extracted_bin" ${extracted_helper:+"$extracted_helper"}; do
      if ! /usr/bin/codesign --verify --strict "$candidate" >/dev/null 2>&1; then
        printf '::error::Apple Developer ID signature verification failed on %s\n' "$candidate" >&2
        rm -rf "$tmp_dir"
        return 1
      fi
      local sig_info
      sig_info="$(/usr/bin/codesign -dv "$candidate" 2>&1)"
      if ! printf '%s\n' "$sig_info" | /usr/bin/grep -qx "TeamIdentifier=P6R899T379"; then
        printf '::error::Unexpected Apple Developer ID TeamIdentifier on %s\n' "$candidate" >&2
        rm -rf "$tmp_dir"
        return 1
      fi
    done

    mkdir -p "$tool_bin"
    /usr/bin/install -m 755 "$extracted_bin" "${tool_bin}/verdictui"
    if [ -n "$extracted_helper" ]; then
      /usr/bin/install -m 755 "$extracted_helper" "${tool_bin}/verdictui-discover"
    fi
    rm -rf "$tmp_dir"
  fi

  export PATH="${tool_bin}:${PATH}"
  if [ -n "${GITHUB_PATH:-}" ]; then
    printf '%s\n' "$tool_bin" >> "$GITHUB_PATH"
  fi
}

if ! install_or_cache_verdictui; then
  finish_unavailable "Could not download or verify VerdictUI ${VERSION} from downloads.vohux.com."
fi

CLI_VERSION="$(verdictui --version 2>/dev/null | head -n 1 || echo "$VERSION")"

# Activate a 24-hour ephemeral CI lease when licence-key is supplied.
if [ -n "$TRIMMED_KEY" ]; then
  export CI="${CI:-true}"
  export GITHUB_ACTIONS="${GITHUB_ACTIONS:-true}"
  ACTIVATE_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-activate.XXXXXX")"
  set +e
  verdictui licence activate "$TRIMMED_KEY" >"$ACTIVATE_OUT"
  ACTIVATE_CODE=$?
  set -e
  if [ "$ACTIVATE_CODE" -ne 0 ]; then
    finish_unavailable "VerdictUI CI licence activation returned exit ${ACTIVATE_CODE}." "$CLI_VERSION" "$ACTIVATE_OUT"
  fi
  rm -f "$ACTIVATE_OUT"
fi

if [ ! -d "$WORKDIR" ]; then
  finish_unavailable "Working directory '${WORKDIR}' does not exist." "$CLI_VERSION"
fi

JSON_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-out.XXXXXX")"
trap 'rm -f "$JSON_OUT"' EXIT INT TERM

set +e
RUN_ARGS="$ARGS" RUN_WORKDIR="$WORKDIR" RUN_JSON_OUT="$JSON_OUT" /usr/bin/python3 - <<'PY'
import os
import shlex
import subprocess
import sys

args = shlex.split(os.environ["RUN_ARGS"])
workdir = os.environ["RUN_WORKDIR"]
json_out = os.environ["RUN_JSON_OUT"]

proc = subprocess.run(
    ["verdictui", *args],
    cwd=workdir,
    stdout=subprocess.PIPE,
    stderr=None,
    text=True,
)
with open(json_out, "w", encoding="utf-8") as fh:
    fh.write(proc.stdout or "")
if proc.stdout:
    sys.stdout.write(proc.stdout)
    if not proc.stdout.endswith("\n"):
        sys.stdout.write("\n")
sys.exit(proc.returncode)
PY
EXIT_CODE=$?
set -e

case "$EXIT_CODE" in
  0)
    VERDICT="PASS"
    ;;
  1)
    VERDICT="FAIL"
    ;;
  *)
    VERDICT="UNAVAILABLE"
    ;;
esac

write_outputs "$EXIT_CODE" "$VERDICT"
write_summary "$VERDICT" "$EXIT_CODE" "$CLI_VERSION" "$JSON_OUT"

if [ "$VERDICT" = "PASS" ]; then
  exit 0
elif [ "$VERDICT" = "FAIL" ]; then
  printf '::error::VerdictUI UI verification failed (exit 1). Inspect cited node IDs and rules in the step summary.\n'
  exit 1
else
  if is_truthy "$FAIL_ON_UNAVAILABLE"; then
    printf '::error::VerdictUI returned exit %s (UNAVAILABLE) and fail-on-unavailable is true.\n' "$EXIT_CODE"
    exit "$EXIT_CODE"
  else
    printf '::warning::VerdictUI returned exit %s (UNAVAILABLE); skipping failure because fail-on-unavailable is false.\n' "$EXIT_CODE"
    exit 0
  fi
fi
