#!/usr/bin/env python3
"""Turn Checkov's JSON report into a short Markdown summary.

Usage: python3 scripts/checkov_summary.py checkov-report/results_json.json

Prints a table of passed, failed and skipped checks per framework, then each
failed check and each skipped check with its reason. In GitHub Actions the
output is also added to the run's summary page.

Exits with 1 if any skip has no written reason, because every exception in
this repository is meant to explain itself.
"""

import json
import os
import re
import sys

NO_REASON = "No comment provided"


def cell(text):
    """Make text safe for a Markdown table cell."""
    return str(text).replace("|", "\\|").replace("\n", " ").strip()


def location(check):
    lines = check.get("file_line_range") or []
    path = check.get("repo_file_path") or check.get("file_path") or ""
    if len(lines) == 2:
        return f"{path.lstrip('/')}:{lines[0]}-{lines[1]}"
    return path.lstrip("/")


def config_list(key, path=".checkov.yaml"):
    """Read a top-level list from the Checkov config, with each entry's # comment."""
    if not os.path.exists(path):
        return []
    skips, in_block = [], False
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if re.match(rf"^{key}:", line):
                in_block = True
                continue
            if in_block and re.match(r"^\S", line):
                in_block = False
            match = re.match(r"^\s*-\s*(\S+)\s*(?:#\s*(.*))?$", line) if in_block else None
            if match:
                skips.append((match.group(1), (match.group(2) or "").strip()))
    return skips


def main(path):
    with open(path, encoding="utf-8") as handle:
        report = json.load(handle)
    reports = report if isinstance(report, list) else [report]

    out = ["## Checkov results", "", "| Framework | Passed | Failed | Skipped |", "|---|---:|---:|---:|"]
    failed, skipped = [], []
    for item in reports:
        framework = item.get("check_type", "none")
        summary = item.get("summary", item)
        out.append(
            f"| {framework} | {summary.get('passed', 0)} | {summary.get('failed', 0)} | {summary.get('skipped', 0)} |"
        )
        results = item.get("results", {})
        failed += [(framework, c) for c in results.get("failed_checks", [])]
        skipped += [(framework, c) for c in results.get("skipped_checks", [])]

    seen = {item.get("check_type") for item in reports}
    quiet = [name for name, _ in config_list("framework") if name not in seen]
    if quiet:
        out += ["", f"Also scanned, with nothing to report: {', '.join(quiet)}."]

    out.append("")
    if failed:
        out += [f"### Failed ({len(failed)})", "", "| Check | What it wants | Resource | Where |", "|---|---|---|---|"]
        for _, c in failed:
            out.append(f"| {c['check_id']} | {cell(c['check_name'])} | {cell(c['resource'])} | {cell(location(c))} |")
        out.append("")
    else:
        out += ["No failed checks.", ""]

    missing = []
    if skipped:
        out += [f"### Skipped on purpose ({len(skipped)})", "", "| Check | Resource | Reason |", "|---|---|---|"]
        for _, c in skipped:
            reason = (c.get("check_result") or {}).get("suppress_comment") or NO_REASON
            if reason.strip() == NO_REASON:
                missing.append(c)
            out.append(f"| {c['check_id']} | {cell(c['resource'])} | {cell(reason)} |")
        out.append("")

    global_skips = config_list("skip-check")
    if global_skips:
        out += [f"### Skipped for the whole repository in .checkov.yaml ({len(global_skips)})", "",
                "| Check | Reason |", "|---|---|"]
        for check_id, reason in global_skips:
            if not reason:
                missing.append(check_id)
            out.append(f"| {check_id} | {cell(reason or NO_REASON)} |")
        out.append("")

    if missing:
        out += [f"**{len(missing)} skip(s) have no reason.** Add one after the check ID, either in the code "
                "(`#checkov:skip=CKV_AWS_123:Why this is accepted`) or as a `# comment` after the ID in .checkov.yaml.", ""]

    print("\n".join(out))
    return 1 if missing else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1]))
