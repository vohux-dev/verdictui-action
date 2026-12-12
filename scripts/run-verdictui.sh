#!/usr/bin/env bash
set -euo pipefail

VERSION="${INPUT_VERSION:-latest}"
if [ -n "${INPUT_PROJECT:-}" ] && [ "${INPUT_WORKING_DIRECTORY:-.}" = "." ]; then
  WORKDIR="$INPUT_PROJECT"
else
  WORKDIR="${INPUT_WORKING_DIRECTORY:-.}"
fi
ARGS="${INPUT_ARGS:-check}"
FORMAT_INPUT="${INPUT_FORMAT:-}"
FLOW_FILE_INPUT="${INPUT_FLOW_FILE:-}"
FILTER_INPUT="${INPUT_FILTER:-}"
MATRIX_INPUT="${INPUT_MATRIX:-false}"
BADGE_FILE_INPUT="${INPUT_BADGE_FILE:-}"
SARIF_FILE_INPUT="${INPUT_SARIF_FILE:-}"
JUNIT_FILE_INPUT="${INPUT_JUNIT_FILE:-}"
OUTPUT_FILE_INPUT="${INPUT_OUTPUT_FILE:-}"
FAIL_ON_UNAVAILABLE="${INPUT_FAIL_ON_UNAVAILABLE:-false}"
ANNOTATE_FINDINGS="${INPUT_ANNOTATE:-true}"
POST_PR_COMMENT="${INPUT_POST_PR_COMMENT:-false}"
COMMENT_TITLE="${INPUT_COMMENT_TITLE:-VerdictUI Verification}"
GH_TOKEN_INPUT="${INPUT_GITHUB_TOKEN:-}"
AUTO_TRIAL="${INPUT_AUTO_TRIAL:-false}"
RAW_KEY="${INPUT_LICENCE_KEY:-${INPUT_LICENSE_KEY:-}}"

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
  local sarif_out="${3:-}"
  local junit_out="${4:-}"
  local file_out="${5:-}"
  local findings_cnt="${6:-0}"
  local badge_out="${7:-}"
  local badge_md="[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)"
  local flow_badge_md="[![VerdictUI Flow](https://img.shields.io/badge/VerdictUI_Flow-${verdict}-C9A84C?style=flat-square)](https://vohux.com/verdictui)"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      printf 'exit-code=%s\n' "$code"
      printf 'verdict=%s\n' "$verdict"
      printf 'findings-count=%s\n' "$findings_cnt"
      printf 'badge-markdown=%s\n' "$badge_md"
      printf 'flow-badge-markdown=%s\n' "$flow_badge_md"
      if [ -n "$sarif_out" ]; then
        printf 'sarif-file=%s\n' "$sarif_out"
      fi
      if [ -n "$junit_out" ]; then
        printf 'junit-file=%s\n' "$junit_out"
      fi
      if [ -n "$file_out" ]; then
        printf 'output-file=%s\n' "$file_out"
      fi
      if [ -n "$badge_out" ]; then
        printf 'badge-file=%s\n' "$badge_out"
      fi
    } >> "$GITHUB_OUTPUT"
  fi
}

write_svg_badge() {
  local verdict="$1"
  local target_path="$2"
  if [ -z "$target_path" ]; then
    return 0
  fi
  BADGE_VERDICT="$verdict" BADGE_PATH="$target_path" /usr/bin/python3 - <<'PY'
import os
from pathlib import Path

verdict = os.environ["BADGE_VERDICT"].strip().upper()
out_path = Path(os.environ["BADGE_PATH"])
out_path.parent.mkdir(parents=True, exist_ok=True)

color = {"PASS": "#C9A84C", "FAIL": "#E05D44"}.get(verdict, "#7A7A85")
text_fill = "#111116" if verdict == "PASS" else "#FFFFFF"
label = "Verified by VerdictUI"
right_w = max(54, len(verdict) * 8 + 18)
left_w = 136
total_w = left_w + right_w
right_x = left_w + right_w / 2.0

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{total_w}" height="20" role="img" aria-label="{label}: {verdict}">
  <title>{label}: {verdict}</title>
  <g shape-rendering="crispEdges">
    <rect width="{left_w}" height="20" fill="#181820"/>
    <rect x="{left_w}" width="{right_w}" height="20" fill="{color}"/>
  </g>
  <g font-family="-apple-system,BlinkMacSystemFont,Segoe UI,DejaVu Sans,Verdana,Geneva,sans-serif" text-rendering="geometricPrecision" font-size="11">
    <text x="{left_w / 2.0:.1f}" y="14" fill="#F5F3EE" text-anchor="middle">{label}</text>
    <text x="{right_x:.1f}" y="14" fill="{text_fill}" font-weight="700" text-anchor="middle">{verdict}</text>
  </g>
</svg>
'''
out_path.write_text(svg, encoding="utf-8")
PY
}

write_summary() {
  local verdict="$1"
  local code="$2"
  local cli_version="$3"
  local json_file="$4"
  local note="${5:-}"
  local elapsed_ms="${6:-}"

  local md_file
  md_file="$(mktemp "${TMPDIR:-/tmp}/verdictui-md.XXXXXX")"

  SUMMARY_VERDICT="$verdict" \
  SUMMARY_EXIT_CODE="$code" \
  SUMMARY_CLI_VERSION="$cli_version" \
  SUMMARY_ARGS="$ARGS" \
  SUMMARY_WORKDIR="$WORKDIR" \
  SUMMARY_JSON_FILE="$json_file" \
  SUMMARY_NOTE="$note" \
  SUMMARY_TITLE="$COMMENT_TITLE" \
  SUMMARY_ELAPSED_MS="$elapsed_ms" \
  /usr/bin/python3 - <<'PY' > "$md_file"
import json
import os

verdict = os.environ["SUMMARY_VERDICT"]
exit_code = os.environ["SUMMARY_EXIT_CODE"]
cli_version = os.environ["SUMMARY_CLI_VERSION"] or "n/a"
args = os.environ["SUMMARY_ARGS"]
workdir = os.environ["SUMMARY_WORKDIR"]
json_file = os.environ["SUMMARY_JSON_FILE"]
note = os.environ.get("SUMMARY_NOTE", "").strip()
title = os.environ.get("SUMMARY_TITLE", "VerdictUI Verification").strip() or "VerdictUI Verification"
overall_elapsed = os.environ.get("SUMMARY_ELAPSED_MS", "").strip()

icon = {"PASS": "✅", "FAIL": "❌", "UNAVAILABLE": "⚠️"}.get(verdict, "ℹ️")
lines = [
    "<!-- verdictui-action-verdict -->",
    "<!-- verdictui-pr-summary -->",
    f"### {icon} {title} — `{verdict}`",
    "",
    "| Field | Value |",
    "| :--- | :--- |",
    f"| **Verdict** | **{verdict}** |",
    f"| **Exit Code** | `{exit_code}` |",
    f"| **Command** | `verdictui {args}` |",
    f"| **Working Directory** | `{workdir}` |",
    f"| **CLI Version** | `{cli_version}` |",
]
if overall_elapsed:
    lines.append(f"| **Latency** | `{overall_elapsed} ms` |")
lines.append("")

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

def first_present(*vals: object) -> object:
    for val in vals:
        if val is not None and not isinstance(val, bool) and val != "":
            return val
    return None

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
        has_any_latency = any(
            isinstance(it, dict)
            and (
                first_present(
                    it.get("elapsedMs"),
                    it.get("elapsed_ms"),
                    it.get("durationMs"),
                    it.get("duration_ms"),
                    (it.get("verdict") if isinstance(it.get("verdict"), dict) else {}).get("elapsedMs"),
                    (it.get("verdict") if isinstance(it.get("verdict"), dict) else {}).get("durationMs"),
                )
                is not None
            )
            for it in targets
        )
        if has_any_latency:
            lines.extend([
                "#### Target Verdicts",
                "",
                "| Surface | Status | Latency | Rules Checked | Findings |",
                "| :--- | :--- | ---: | ---: | ---: |",
            ])
        else:
            lines.extend([
                "#### Target Verdicts",
                "",
                "| Surface | Status | Rules Checked | Findings |",
                "| :--- | :--- | ---: | ---: |",
            ])
        for item in targets[:25]:
            if not isinstance(item, dict):
                continue
            name = clean_cell(item.get("name") or item.get("id") or item.get("scenario") or item.get("target") or "target")
            surface = clean_cell(item.get("surface") or item.get("kind") or "ui")
            raw_v = item.get("verdict")
            v_dict = raw_v if isinstance(raw_v, dict) else {}
            status_val = (
                item.get("status")
                or (v_dict.get("status") if v_dict else None)
                or (raw_v if isinstance(raw_v, str) else None)
                or ("PASS" if item.get("passed") is True else ("FAIL" if item.get("passed") is False else verdict))
            )
            t_verdict = clean_cell(str(status_val).upper())
            lat_raw = first_present(
                item.get("elapsedMs"),
                item.get("elapsed_ms"),
                item.get("durationMs"),
                item.get("duration_ms"),
                v_dict.get("elapsedMs"),
                v_dict.get("durationMs"),
            )
            rc_raw = first_present(
                item.get("rulesChecked"),
                item.get("rules_checked"),
                item.get("ruleCount"),
                v_dict.get("rulesChecked"),
                v_dict.get("rules_checked"),
                v_dict.get("ruleCount"),
            )
            rules_checked = clean_cell(rc_raw) if rc_raw is not None else "—"
            f_list = item.get("findings") if isinstance(item.get("findings"), list) else v_dict.get("findings")
            fc_raw = first_present(item.get("findingCount"), item.get("finding_count"), v_dict.get("findingCount"))
            f_count = len(f_list) if isinstance(f_list, list) else int(fc_raw if fc_raw is not None else 0)
            if has_any_latency:
                lat_cell = f"{round(float(lat_raw))} ms" if isinstance(lat_raw, (int, float)) else (clean_cell(lat_raw) if lat_raw is not None else "—")
                lines.append(f"| `{name}` (`{surface}`) | **{t_verdict}** | {lat_cell} | {rules_checked} | {f_count} |")
            else:
                lines.append(f"| `{name}` (`{surface}`) | **{t_verdict}** | {rules_checked} | {f_count} |")
        lines.append("")

    findings = []
    if isinstance(data.get("findings"), list):
        findings.extend(data["findings"])
    if isinstance(targets, list):
        for item in targets:
            if not isinstance(item, dict):
                continue
            raw_v = item.get("verdict")
            item_findings = item.get("findings") if isinstance(item.get("findings"), list) else (raw_v.get("findings") if isinstance(raw_v, dict) else None)
            if isinstance(item_findings, list):
                for f in item_findings:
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
            "<details><summary>Agent Repair Brief (exact <code>nodeID</code> fixes for coding agents)</summary>",
            "",
            "```text",
        ])
        for f in findings[:25]:
            if not isinstance(f, dict):
                continue
            tgt = str(f.get("_target") or "target")
            sev = str(f.get("severity") or "error").upper()
            rule = str(f.get("rule") or f.get("code") or "rule")
            node = str(f.get("nodeID") or f.get("node_id") or f.get("nodePath") or f.get("node") or "root")
            msg = str(f.get("message") or f.get("summary") or f.get("detail") or "").replace("\n", " ")
            sug = str(f.get("suggestion") or "").replace("\n", " ")
            fix_part = f" | fix: {sug}" if sug else ""
            lines.append(f"- [{tgt}] {sev} [{rule}] node=`{node}`: {msg}{fix_part}")

        patch_suggestions = []
        if isinstance(data.get("patchSuggestions"), list):
            patch_suggestions.extend(data["patchSuggestions"])
        if isinstance(targets, list):
            for item in targets:
                if isinstance(item, dict) and isinstance(item.get("patchSuggestions"), list):
                    patch_suggestions.extend(item["patchSuggestions"])
        for ps in patch_suggestions[:15]:
            if not isinstance(ps, dict):
                continue
            pnode = str(ps.get("nodeID") or ps.get("node_id") or "root")
            prule = str(ps.get("rule") or "rule")
            swift_snip = str(ps.get("swiftUISnippet") or "").replace("\n", " ")
            web_snip = str(ps.get("webSnippet") or "").replace("\n", " ")
            if swift_snip:
                lines.append(f"  patch[swiftui] ({prule} @ {pnode}): {swift_snip}")
            if web_snip:
                lines.append(f"  patch[web/css] ({prule} @ {pnode}): {web_snip}")

        lines.extend([
            "```",
            "</details>",
            "",
        ])

    # Reduced-motion parity table (@default-motion vs @reduced-motion)
    rm_pairs = {}
    if isinstance(targets, list):
        for item in targets:
            if not isinstance(item, dict):
                continue
            raw_name = str(item.get("name") or item.get("id") or "")
            if raw_name.endswith("@default-motion") or raw_name.endswith("@reduced-motion"):
                base, variant = raw_name.rsplit("@", 1)
                raw_v = item.get("verdict")
                v_dict = raw_v if isinstance(raw_v, dict) else {}
                st = str(
                    item.get("status")
                    or (v_dict.get("status") if v_dict else None)
                    or ("PASS" if item.get("passed") is True else ("FAIL" if item.get("passed") is False else verdict))
                ).upper()
                rm_pairs.setdefault(base, {})[variant] = st
    rm_rows = []
    for base, variants in sorted(rm_pairs.items()):
        if "default-motion" in variants or "reduced-motion" in variants:
            dm = variants.get("default-motion", "—")
            rm = variants.get("reduced-motion", "—")
            parity = "Parity" if dm == rm and dm != "—" else ("Diverged" if dm != "—" and rm != "—" else "Partial")
            rm_rows.append(f"| `{clean_cell(base)}` | **{clean_cell(dm)}** | **{clean_cell(rm)}** | {parity} |")
    if rm_rows:
        lines.extend([
            "#### Reduced-Motion Parity",
            "",
            "| Target | Default Motion | Reduced Motion | Parity |",
            "| :--- | :---: | :---: | :---: |",
            *rm_rows,
            "",
        ])

    diff_rows = []
    if isinstance(targets, list):
        for item in targets:
            if not isinstance(item, dict):
                continue
            d = item.get("delta") or item.get("baselineDelta")
            b = item.get("baseline") if isinstance(item.get("baseline"), dict) else {}
            if isinstance(d, dict) or b:
                tname = clean_cell(item.get("name") or item.get("id") or "target")
                add_c = len((d or {}).get("added") or [])
                rem_c = len((d or {}).get("removed") or [])
                chg_c = len((d or {}).get("changed") or [])
                b_status = clean_cell(b.get("status") or ("matched" if b.get("matched") is True else ("drifted" if b.get("matched") is False else "—")))
                if add_c or rem_c or chg_c or b:
                    diff_rows.append(f"| `{tname}` | {b_status} | +{add_c} | -{rem_c} | ~{chg_c} |")
    if diff_rows:
        lines.extend([
            "#### Baseline & Semantic Diff",
            "",
            "| Target | Baseline | +Added | -Removed | ~Changed |",
            "| :--- | :--- | ---: | ---: | ---: |",
            *diff_rows,
            "",
        ])

lines.extend([
    "---",
    "[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)",
    "",
    "<details><summary>Add the <b>Verified by VerdictUI</b> badge to your <code>README.md</code></summary>",
    "",
    "```markdown",
    "[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)",
    "```",
    "</details>",
    "",
    "*Verified by [VerdictUI](https://vohux.com/verdictui) — deterministic SwiftUI, AppKit, Simulator & Web UI verification*",
    "",
])

print("\n".join(lines))
PY

  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    cat "$md_file" >> "$GITHUB_STEP_SUMMARY"
  fi

  if is_truthy "$POST_PR_COMMENT"; then
    COMMENT_MD_FILE="$md_file" \
    COMMENT_GH_TOKEN="$GH_TOKEN_INPUT" \
    /usr/bin/python3 - <<'PY'
import json
import os
import urllib.error
import urllib.request

token = os.environ.get("COMMENT_GH_TOKEN", "").strip()
event_name = os.environ.get("GITHUB_EVENT_NAME", "")
event_path = os.environ.get("GITHUB_EVENT_PATH", "")
repo = os.environ.get("GITHUB_REPOSITORY", "")
api_url = os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/")
md_path = os.environ["COMMENT_MD_FILE"]

if not token or not repo or event_name not in ("pull_request", "pull_request_target") or not os.path.isfile(event_path):
    raise SystemExit(0)

try:
    with open(event_path, "r", encoding="utf-8") as fh:
        ev = json.load(fh)
    pr_number = (ev.get("pull_request") or {}).get("number") or ev.get("number")
    if not pr_number:
        raise SystemExit(0)
    with open(md_path, "r", encoding="utf-8") as fh:
        body = fh.read()
except Exception as exc:
    print(f"::warning::VerdictUI PR comment preparation skipped: {exc}")
    raise SystemExit(0)

headers = {
    "Authorization": f"Bearer {token}",
    "Accept": "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "vohux-dev-verdictui-action",
    "Content-Type": "application/json",
}
markers = ("<!-- verdictui-action-verdict -->", "<!-- verdictui-pr-summary -->")

try:
    existing_id = None
    page = 1
    max_pages = 20
    while page <= max_pages:
        comments_url = f"{api_url}/repos/{repo}/issues/{pr_number}/comments?per_page=100&page={page}"
        req = urllib.request.Request(comments_url, headers=headers, method="GET")
        with urllib.request.urlopen(req, timeout=15) as resp:
            comments = json.loads(resp.read().decode("utf-8"))
        if not isinstance(comments, list) or not comments:
            break
        for c in comments:
            c_body = (c.get("body") or "") if isinstance(c, dict) else ""
            if any(m in c_body for m in markers):
                existing_id = c.get("id")
                break
        if existing_id is not None or len(comments) < 100:
            break
        page += 1

    if existing_id is not None:
        patch_url = f"{api_url}/repos/{repo}/issues/comments/{existing_id}"
        req2 = urllib.request.Request(patch_url, data=json.dumps({"body": body}).encode("utf-8"), headers=headers, method="PATCH")
        with urllib.request.urlopen(req2, timeout=15):
            pass
    else:
        post_url = f"{api_url}/repos/{repo}/issues/{pr_number}/comments"
        req2 = urllib.request.Request(post_url, data=json.dumps({"body": body}).encode("utf-8"), headers=headers, method="POST")
        with urllib.request.urlopen(req2, timeout=15):
            pass
except urllib.error.HTTPError as exc:
    print(f"::warning::VerdictUI sticky PR comment skipped (HTTP {exc.code}; likely read-only fork token).")
except Exception as exc:
    print(f"::warning::VerdictUI sticky PR comment failed cleanly: {exc}")
PY
  fi

  rm -f "$md_file"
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

if [ "$VERSION" = "latest" ]; then
  RESOLVED_VERSION="$(/usr/bin/curl -fsSL "https://downloads.vohux.com/verdictui/latest.json" 2>/dev/null | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])' 2>/dev/null || true)"
  if [ -n "$RESOLVED_VERSION" ]; then
    VERSION="$RESOLVED_VERSION"
  else
    VERSION="1.4.4"
  fi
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

# Activate a 24-hour ephemeral CI lease when licence-key is supplied,
# or activate a 15-day no-card trial lease when auto-trial is enabled.
if [ -n "$TRIMMED_KEY" ]; then
  export CI="${CI:-true}"
  export GITHUB_ACTIONS="${GITHUB_ACTIONS:-true}"
  ACTIVATE_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-activate.XXXXXX")"
  set +e
  printf '%s\n' "$TRIMMED_KEY" | verdictui licence activate - >"$ACTIVATE_OUT"
  ACTIVATE_CODE=$?
  set -e
  if [ "$ACTIVATE_CODE" -ne 0 ]; then
    finish_unavailable "VerdictUI CI licence activation returned exit ${ACTIVATE_CODE}." "$CLI_VERSION" "$ACTIVATE_OUT"
  fi
  rm -f "$ACTIVATE_OUT"
elif is_truthy "$AUTO_TRIAL"; then
  export CI="${CI:-true}"
  export GITHUB_ACTIONS="${GITHUB_ACTIONS:-true}"
  TRIAL_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-trial.XXXXXX")"
  set +e
  verdictui licence trial >"$TRIAL_OUT" 2>&1
  TRIAL_CODE=$?
  set -e
  if [ "$TRIAL_CODE" -ne 0 ]; then
    printf '::warning::VerdictUI auto-trial returned exit %s (requires VerdictUI >= 1.4.2); continuing.\n' "$TRIAL_CODE"
  fi
  rm -f "$TRIAL_OUT"
fi

if [ ! -d "$WORKDIR" ]; then
  finish_unavailable "Working directory '${WORKDIR}' does not exist." "$CLI_VERSION"
fi

if [ -n "$FLOW_FILE_INPUT" ] && [ "$ARGS" = "check" ]; then
  ARGS="flow ${FLOW_FILE_INPUT}"
fi

if [ -n "$FORMAT_INPUT" ]; then
  case "$FORMAT_INPUT" in
    json|sarif|junit|github|markdown|agent-brief|gitlab|buildkite|xcode-cloud) ;;
    *)
      finish_unavailable "Invalid format '${FORMAT_INPUT}'; expected one of json, sarif, junit, github, markdown, agent-brief, gitlab, buildkite, or xcode-cloud." "$CLI_VERSION"
      ;;
  esac
fi

resolve_report_path() {
  local rel="$1"
  if [ -z "$rel" ]; then
    return 0
  fi
  if [ "$WORKDIR" = "." ] || [ "${rel#/}" != "$rel" ]; then
    printf '%s\n' "$rel"
  else
    printf '%s/%s\n' "${WORKDIR%/}" "$rel"
  fi
}

EMIT_SARIF_FILE="$(resolve_report_path "$SARIF_FILE_INPUT")"
EMIT_JUNIT_FILE="$(resolve_report_path "$JUNIT_FILE_INPUT")"
EMIT_OUTPUT_FILE="$(resolve_report_path "$OUTPUT_FILE_INPUT")"
EMIT_BADGE_FILE="$(resolve_report_path "$BADGE_FILE_INPUT")"

JSON_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-out.XXXXXX")"
META_OUT="$(mktemp "${TMPDIR:-/tmp}/verdictui-meta.XXXXXX")"
trap 'rm -f "$JSON_OUT" "$META_OUT"' EXIT INT TERM

set +e
RUN_ARGS="$ARGS" \
RUN_WORKDIR="$WORKDIR" \
RUN_JSON_OUT="$JSON_OUT" \
RUN_META_OUT="$META_OUT" \
RUN_ANNOTATE="$ANNOTATE_FINDINGS" \
RUN_FORMAT="$FORMAT_INPUT" \
RUN_FILTER="$FILTER_INPUT" \
RUN_MATRIX="$MATRIX_INPUT" \
RUN_SARIF_FILE="$SARIF_FILE_INPUT" \
RUN_JUNIT_FILE="$JUNIT_FILE_INPUT" \
RUN_OUTPUT_FILE="$OUTPUT_FILE_INPUT" \
/usr/bin/python3 - <<'PY'
import html
import json
import os
import shlex
import subprocess
import sys
import time
from pathlib import Path

args = shlex.split(os.environ["RUN_ARGS"])
workdir = os.environ["RUN_WORKDIR"]
json_out = os.environ["RUN_JSON_OUT"]
meta_out = os.environ["RUN_META_OUT"]
annotate_raw = os.environ.get("RUN_ANNOTATE", "true").strip().lower()
emit_annotations = annotate_raw in ("true", "1", "yes", "on")
fmt = os.environ.get("RUN_FORMAT", "").strip()
flt = os.environ.get("RUN_FILTER", "").strip()
mtx = os.environ.get("RUN_MATRIX", "false").strip().lower()
sarif_file = os.environ.get("RUN_SARIF_FILE", "").strip()
junit_file = os.environ.get("RUN_JUNIT_FILE", "").strip()
output_file = os.environ.get("RUN_OUTPUT_FILE", "").strip()

if not args:
    args = ["check"]

def has_flag(flag: str) -> bool:
    return flag in args or any(a.startswith(f"{flag}=") for a in args)

def cli_supports_multi_out() -> bool:
    try:
        probe = subprocess.run(
            ["verdictui", "check", "--help"],
            cwd=workdir,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=10,
        )
        help_text = (probe.stdout or "") + "\n" + (probe.stderr or "")
        return "--sarif-out" in help_text and "--junit-out" in help_text
    except Exception:
        return False

def render_junit_from_report(report: dict) -> str:
    checks = report.get("checks")
    if not isinstance(checks, list):
        checks = []
    failures = sum(1 for c in checks if isinstance(c, dict) and c.get("status") == "fail")
    errors = sum(1 for c in checks if isinstance(c, dict) and c.get("status") == "unavailable")
    if not checks and report.get("status") == "unavailable":
        errors = 1
    total = len(checks) if checks else (1 if errors else 0)
    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<testsuites tests="{total}" failures="{failures}" errors="{errors}">',
        f'  <testsuite name="VerdictUI" tests="{total}" failures="{failures}" errors="{errors}">',
    ]
    if not checks and errors:
        msg = html.escape(str(report.get("error") or "Declared target could not be verified."), quote=True)
        lines.extend([
            '    <testcase name="verdictui-check" classname="VerdictUI">',
            f'      <error type="verdictui-unavailable" message="{msg}">{msg}</error>',
            '    </testcase>',
        ])
    for entry in checks:
        if not isinstance(entry, dict):
            continue
        name = html.escape(str(entry.get("name") or "check"), quote=True)
        st = str(entry.get("status") or "unavailable")
        lines.append(f'    <testcase name="{name}" classname="VerdictUI">')
        if st == "fail":
            findings = ((entry.get("verdict") or {}).get("findings") or []) if isinstance(entry.get("verdict"), dict) else []
            details = "; ".join(
                f"[{f.get('rule', 'finding')}] {f.get('nodeID', '')}: {f.get('message', '')}"
                for f in findings if isinstance(f, dict)
            ) or "UI verification failed"
            esc = html.escape(details, quote=True)
            lines.append(f'      <failure type="verdictui-fail" message="{esc}">{esc}</failure>')
        elif st != "pass":
            msg = html.escape(str(entry.get("error") or "Declared target could not be verified."), quote=True)
            lines.append(f'      <error type="verdictui-unavailable" message="{msg}">{msg}</error>')
        lines.append("    </testcase>")
    lines.extend(["  </testsuite>", "</testsuites>", ""])
    return "\n".join(lines)

def write_work_file(rel_or_abs: str, content: str) -> None:
    target = Path(rel_or_abs) if os.path.isabs(rel_or_abs) else Path(workdir) / rel_or_abs
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding="utf-8")

pending_junit_fallback = ""
pending_output_fallback = ""

if args[0] == "check":
    if flt and not has_flag("--filter"):
        args.extend(["--filter", flt])
    if mtx and mtx not in ("false", "0", "no", "off") and not has_flag("--matrix"):
        args.append("--matrix")
        if mtx in ("four-viewport", "appearance", "full") and not has_flag("--matrix-preset"):
            args.extend(["--matrix-preset", mtx])
    requested = [x for x in (sarif_file, junit_file, output_file) if x]
    if len(requested) > 1 and cli_supports_multi_out():
        if sarif_file and not has_flag("--sarif-out"):
            args.extend(["--sarif-out", sarif_file])
        if junit_file and not has_flag("--junit-out"):
            args.extend(["--junit-out", junit_file])
        if output_file and not has_flag("--output"):
            if fmt and fmt != "json" and not has_flag("--format"):
                args.extend(["--format", fmt])
            args.extend(["--output", output_file])
        elif fmt and fmt != "json" and not has_flag("--format"):
            args.extend(["--format", fmt])
    else:
        if sarif_file and not has_flag("--output"):
            if not has_flag("--format"):
                args.extend(["--format", "sarif"])
            args.extend(["--output", sarif_file])
            pending_junit_fallback = junit_file
            pending_output_fallback = output_file
        elif junit_file and not has_flag("--output"):
            if not has_flag("--format"):
                args.extend(["--format", "junit"])
            args.extend(["--output", junit_file])
            pending_output_fallback = output_file
        elif output_file and not has_flag("--output"):
            if fmt and fmt != "json" and not has_flag("--format"):
                args.extend(["--format", fmt])
            args.extend(["--output", output_file])
        elif fmt and fmt != "json" and not has_flag("--format"):
            args.extend(["--format", fmt])

started_ns = time.monotonic_ns()
proc = subprocess.run(
    ["verdictui", *args],
    cwd=workdir,
    stdout=subprocess.PIPE,
    stderr=None,
    text=True,
)
elapsed_ms = max(1, round((time.monotonic_ns() - started_ns) / 1_000_000))
raw_stdout = proc.stdout or ""
parsed_report = None
try:
    parsed_report = json.loads(raw_stdout) if raw_stdout.strip() else None
except Exception:
    parsed_report = None

if isinstance(parsed_report, dict) and (pending_junit_fallback or pending_output_fallback):
    if pending_junit_fallback:
        write_work_file(pending_junit_fallback, render_junit_from_report(parsed_report))
    if pending_output_fallback:
        write_work_file(pending_output_fallback, json.dumps(parsed_report, indent=2) + "\n")

def esc_msg(s: str) -> str:
    return s.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")

def esc_prop(s: str) -> str:
    return esc_msg(s).replace(":", "%3A").replace(",", "%2C")

all_findings: list[dict] = []
if isinstance(parsed_report, dict):
    if isinstance(parsed_report.get("findings"), list):
        for f in parsed_report["findings"]:
            if isinstance(f, dict):
                all_findings.append(dict(f))
    targets = parsed_report.get("targets") or parsed_report.get("checks") or parsed_report.get("results")
    if isinstance(targets, list):
        for item in targets:
            if not isinstance(item, dict):
                continue
            t_name = str(item.get("name") or item.get("id") or item.get("scenario") or "")
            raw_v = item.get("verdict")
            item_findings = (
                item.get("findings")
                if isinstance(item.get("findings"), list)
                else (raw_v.get("findings") if isinstance(raw_v, dict) else None)
            )
            if isinstance(item_findings, list):
                for f in item_findings:
                    if isinstance(f, dict):
                        enriched = dict(f)
                        enriched.setdefault("_target", t_name)
                        all_findings.append(enriched)

default_manifest = ".verdictui/checks.json" if (Path(workdir) / ".verdictui" / "checks.json").is_file() else ""
if emit_annotations and all_findings:
    for f in all_findings[:50]:
        sev = str(f.get("severity") or "error").strip().lower()
        level = "warning" if sev in ("warning", "warn", "info") else "error"
        rule = str(f.get("rule") or f.get("code") or "verdictui-finding").strip()
        target_name = str(f.get("_target") or "").strip()
        node = str(f.get("nodeID") or f.get("node_id") or f.get("nodePath") or "root").strip()
        msg = str(f.get("message") or f.get("summary") or "UI verification finding").strip()
        file_val = str(f.get("file") or f.get("sourceFile") or default_manifest).strip()
        line_val = f.get("line") or f.get("startLine")
        title_val = f"VerdictUI {rule}" + (f" ({target_name})" if target_name else "")
        props = [f"title={esc_prop(title_val)}"]
        if file_val:
            props.append(f"file={esc_prop(file_val)}")
        if isinstance(line_val, int) and line_val > 0:
            props.append(f"line={line_val}")
        sys.stdout.write(f"::{level} {','.join(props)}::{esc_msg(f'[{node}] {msg}')}\n")

with open(meta_out, "w", encoding="utf-8") as mf:
    json.dump({"elapsed_ms": elapsed_ms, "findings_count": len(all_findings)}, mf)
with open(json_out, "w", encoding="utf-8") as fh:
    fh.write(raw_stdout)
if raw_stdout:
    sys.stdout.write(raw_stdout)
    if not raw_stdout.endswith("\n"):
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

RUN_ELAPSED_MS="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("elapsed_ms",""))' "$META_OUT" 2>/dev/null || true)"
FINDINGS_COUNT="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("findings_count",0))' "$META_OUT" 2>/dev/null || echo 0)"

write_svg_badge "$VERDICT" "$EMIT_BADGE_FILE"
write_outputs "$EXIT_CODE" "$VERDICT" "$EMIT_SARIF_FILE" "$EMIT_JUNIT_FILE" "$EMIT_OUTPUT_FILE" "$FINDINGS_COUNT" "$EMIT_BADGE_FILE"
write_summary "$VERDICT" "$EXIT_CODE" "$CLI_VERSION" "$JSON_OUT" "" "$RUN_ELAPSED_MS"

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
