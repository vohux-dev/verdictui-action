# VerdictUI GitHub Action (`vohux-dev/verdictui-action`)

[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)
[![Release](https://img.shields.io/github/v/release/vohux-dev/verdictui-action?style=flat-square&color=C9A84C)](https://github.com/vohux-dev/verdictui-action/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

Run **deterministic SwiftUI, AppKit, Live macOS AX, iOS/visionOS Simulator, and Web UI verification** in GitHub Actions on `macos-*` runners — **zero pixel flake**, settled virtual clocks, and machine-readable `PASS` / `FAIL` / `UNAVAILABLE` verdicts with cited node IDs, inline GitHub diff annotations, and rule names.

- **Website & 15-Day Free Trial:** [https://vohux.com/verdictui](https://vohux.com/verdictui)
- **AI Agent & MCP Plugin (30 Tools):** [vohux-dev/verdictui-plugin](https://github.com/vohux-dev/verdictui-plugin)

---

## Quick Start

Add `.github/workflows/verdictui.yml` to your repository:

```yaml
name: UI Verification

on:
  pull_request:
  push:
    branches: [main]

jobs:
  verdictui:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4

      - name: Verify UI with VerdictUI
        id: ui
        uses: vohux-dev/verdictui-action@v1
        with:
          licence-key: ${{ secrets.VERDICTUI_LICENSE_KEY }}
          args: check
```

Every run writes a structured **GitHub Step Summary** containing the normalized verdict (`PASS`, `FAIL`, or `UNAVAILABLE`), target breakdown, cited node IDs, and rule names — while separating real UI defects (`exit 1`) from runner/environment unavailability (`exit 2`).

---

## Add the `Verified by VerdictUI` Badge to Your `README.md`

Show contributors and users that every pull request passes deterministic geometric & accessibility verification:

[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)

```markdown
[![Verified by VerdictUI](https://img.shields.io/badge/Verified_by-VerdictUI-C9A84C?style=flat-square)](https://vohux.com/verdictui)
```

---

## Inputs

| Input | Required | Default | Description |
| :--- | :---: | :---: | :--- |
| `licence-key` (or `license-key`) | No | `""` | VerdictUI licence key (`${{ secrets.VERDICTUI_LICENSE_KEY }}`). Masks the secret via `::add-mask::` and activates a **24-hour ephemeral CI lease** via `verdictui licence activate` without consuming developer Mac slots. |
| `auto-trial` | No | `"false"` | Automatically activate a **15-day no-card VerdictUI trial lease** via `verdictui licence trial` when `licence-key` is unset (requires VerdictUI `>= 1.4.2`). |
| `version` | No | `"latest"` | VerdictUI Universal macOS CLI version downloaded from `downloads.vohux.com`, Apple-codesign verified (`TeamIdentifier=P6R899T379`), and cached in `$RUNNER_TOOL_CACHE` when `verdictui` is not already in `PATH`. |
| `working-directory` | No | `"."` | Directory in which `verdictui` runs (useful for monorepos). |
| `args` | No | `"check"` | CLI subcommand and flags passed to `verdictui` (e.g. `check`, `verify --scenario Checkout`, `sweep --scenario Onboarding`, or `web verify https://staging.example.com`). |
| `format` | No | `""` | Optional `verdictui check` output format (`json`, `sarif`, `junit`, `github`, or `markdown`; requires VerdictUI `>= 1.4.2`). |
| `filter` | No | `""` | Run only declared checks whose name contains this substring (`verdictui check --filter`; requires VerdictUI `>= 1.4.2`). |
| `matrix` | No | `"false"` | Expand checks across VerdictUI's deterministic 4-viewport Light/Dark matrix (`"true"` / `"four-viewport"`, `"appearance"`, or `"full"`; requires VerdictUI `>= 1.4.4`). |
| `badge-file` | No | `""` | Write a self-contained flat-square `"Verified by VerdictUI"` SVG status badge (`PASS` / `FAIL` / `UNAVAILABLE`) to this path (e.g. `.verdictui/badge.svg`). |
| `sarif-file` | No | `""` | Write a SARIF 2.1.0 report to this path while keeping JSON on stdout for step summaries and sticky PR comments (pair with `github/codeql-action/upload-sarif@v3`). |
| `junit-file` | No | `""` | Write a JUnit XML report to this path while keeping JSON on stdout for summaries/PR comments. |
| `output-file` | No | `""` | Write the report selected by `format` to this path while keeping JSON on stdout. |
| `fail-on-unavailable` | No | `"false"` | When `"true"`, exits nonzero if `verdictui` returns `2` (`UNAVAILABLE` — e.g. missing target binary or unreachable staging URL). When `"false"` (default), only real UI defects (`exit 1`) fail the check. |
| `annotate` | No | `"true"` | Emit per-finding GitHub Actions workflow annotations (`::error` / `::warning` with `file`, `line`, `rule`, and cited `nodeID`) directly on the PR Files Changed & Checks tabs. |
| `post-pr-comment` | No | `"false"` | When `"true"` on `pull_request` events, posts or updates an idempotent sticky PR verdict comment (`<!-- verdictui-pr-summary -->` with `Surface \| Status \| Latency \| Rules Checked \| Findings`). |
| `github-token` | No | `${{ github.token }}` | GitHub token used to upsert the sticky PR verdict comment when `post-pr-comment` is `"true"`. |
| `comment-title` | No | `"VerdictUI Verification"` | Heading used in the sticky PR comment and step summary. |

### Sticky Pull Request Verdict Comments (`v1.1.0+`)

```yaml
permissions:
  contents: read
  pull-requests: write

steps:
  - uses: actions/checkout@v4
  - uses: vohux-dev/verdictui-action@v1
    with:
      licence-key: ${{ secrets.VERDICTUI_LICENSE_KEY }}
      args: check
      post-pr-comment: 'true'
```

---

## Outputs

| Output | Values | Description |
| :--- | :--- | :--- |
| `exit-code` | `0`, `1`, `2` | Raw process exit code from `verdictui`. |
| `verdict` | `PASS`, `FAIL`, `UNAVAILABLE` | Three-valued semantic verdict (`0` = `PASS`, `1` = `FAIL`, `2` = `UNAVAILABLE`). |
| `sarif-file` | path | Path to the generated SARIF 2.1.0 file when `sarif-file` is configured. |
| `junit-file` | path | Path to the generated JUnit XML file when `junit-file` is configured. |
| `output-file` | path | Path to the generated report file when `output-file` is configured. |
| `findings-count` | integer | Total number of cited UI findings observed across all verified targets. |
| `badge-file` | path | Path to the generated SVG status badge when `badge-file` is configured. |
| `badge-markdown` | string | Copy-pasteable Markdown shield snippet advertising `Verified by VerdictUI`. |

### Three-Valued Exit Semantics

VerdictUI never conflates infrastructure faults with product UI regressions:

- **`0` (`PASS`)** — Every declared SwiftUI, AppKit, live-AX, or web check passed geometric and accessibility rules (`sibling-overlap`, `content-overlap`, `clipped-content`, `offscreen`, `tap-target`, `truncation`, `low-contrast`, `zero-size`).
- **`1` (`FAIL`)** — A verdict was produced and **the UI has a real defect**, reported with exact `nodeID` and `rule` citations. Always fails the step.
- **`2` (`UNAVAILABLE`)** — No verdict could be produced (for example, unactivated runner or unreachable preview host). Controlled by `fail-on-unavailable` (`"false"` by default).

---

## Advanced Examples

### GitHub Code Scanning (SARIF 2.1.0), JUnit & Scoped PR Filters (`v1.3.0+`)
Generate `.verdictui/checks.json` and a starter workflow in any repo with `verdictui init --ci`, then emit **both** SARIF 2.1.0 and JUnit XML in a single `verdictui check` pass while keeping JSON on stdout for step summaries and sticky PR comments:

```yaml
- name: Verify UI & Emit SARIF + JUnit
  id: ui
  uses: vohux-dev/verdictui-action@v1
  with:
    auto-trial: 'true'
    filter: dashboard
    sarif-file: verdictui.sarif
    junit-file: verdictui-junit.xml
    post-pr-comment: 'true'

- name: Upload SARIF to GitHub Code Scanning
  if: always() && steps.ui.outputs.sarif-file != ''
  uses: github/codeql-action/upload-sarif@v3
  with:
    sarif_file: ${{ steps.ui.outputs.sarif-file }}
```

### Verify a Specific SwiftUI Scenario Across Dynamic Type & Dark Mode
```yaml
- name: Sweep Onboarding Matrix
  uses: vohux-dev/verdictui-action@v1
  with:
    licence-key: ${{ secrets.VERDICTUI_LICENSE_KEY }}
    working-directory: apps/macos
    args: sweep OnboardingScenario
    fail-on-unavailable: 'true'
```

### Gate Preview Deployments on Web Layout & Contrast Rules
```yaml
- name: Verify Preview Deployment Layout
  id: web_ui
  uses: vohux-dev/verdictui-action@v1
  with:
    licence-key: ${{ secrets.VERDICTUI_LICENSE_KEY }}
    args: web verify "${{ steps.deploy.outputs.preview_url }}"
    fail-on-unavailable: 'true'
```

### Semantically Judge Booted iOS, iPadOS & visionOS Simulators (`v1.4.0+` / VerdictUI `1.4.4+`)
```yaml
- name: Boot & Semantically Verify iPhone 16 Pro Simulator
  uses: vohux-dev/verdictui-action@v1
  with:
    licence-key: ${{ secrets.VERDICTUI_LICENSE_KEY }}
    args: simulator verify --device "iPhone 16 Pro" --bundle-id com.example.MyApp --expect-text "Welcome"
    post-pr-comment: 'true'
```

---

## Pricing & Ephemeral 24-Hour CI Leases

VerdictUI is licensed transparently via **Polar.sh** (`vohux-inc`) with a **15-day free trial** on every plan:

| Plan | Price | Included Seats & CI Runner Leases |
| :--- | :--- | :--- |
| **Developer** | **US$12/mo** or **US$99/yr** | Up to 3 developer Macs + **ephemeral 24-hour CI leases** (never consumes Mac slots) |
| **Team** | **US$39/mo** or **US$349/yr** | 5 seats / up to 15 developer Macs + **ephemeral 24-hour CI leases** |

Start your **15-day free trial** at **[https://vohux.com/verdictui](https://vohux.com/verdictui)**, then store your key in GitHub **Settings -> Secrets and variables -> Actions** as `VERDICTUI_LICENSE_KEY`.

---

## Security & Supply-Chain Integrity

1. **Secret Masking:** `licence-key` is masked immediately via `::add-mask::` and exchanged for an Ed25519-signed 24-hour CI lease (`~/Library/Application Support/VerdictUI/licence.json`, mode `0600`) that never embeds the raw licence key.
2. **Apple Developer ID Verification:** Downloaded Universal macOS archives (`downloads.vohux.com`) are verified with `/usr/bin/codesign --verify --strict` against Vohux Inc.'s Apple Developer ID (`TeamIdentifier=P6R899T379`) and SHA-256 checked against `latest.json` before execution.
3. **Injection-Safe Execution:** Action inputs are passed exclusively through environment variables into `scripts/run-verdictui.sh` and tokenized via Python `shlex.split` without `eval`.

---

## License

MIT License — Copyright (c) 2026 [Vohux Inc.](https://vohux.com) See [LICENSE](LICENSE).
