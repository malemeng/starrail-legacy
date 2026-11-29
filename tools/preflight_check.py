#!/usr/bin/env python3
"""Pre-release static checks and core Godot regression runner for Starrail Legacy."""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Matches a GDScript double-quoted string literal followed by the `%` format operator.
FORMAT_CALL_RE = re.compile(r'"((?:[^"\\]|\\.)*)"\s*%(?!=)')
# Valid GDScript String % specifiers: %%, or %[flags][width][.precision][cdioxXefsv]
VALID_SPEC_RE = re.compile(r'^%(?:%|[-+ 0#]*(?:\*|\d+)?(?:\.(?:\*|\d+))?[cdioxXefsv])')

DEFAULT_GODOT_PATHS = [
    r"J:\dev\godot\tools\Godot_v4.6.3-stable_win64_console.exe",
    r"J:\dev\godot\tools\Godot_v4.6.3-stable_win64.exe",
]

CORE_TESTS = [
    "tests/touch_flight.gd",
    "tests/refit_bench.gd",
    "tests/voyage_tracker.gd",
    "tests/fleet_orders.gd",
    "tests/open_navigation.gd",
]


def iter_gd_files() -> list[Path]:
    files: list[Path] = []
    for path in ROOT.rglob("*.gd"):
        rel_parts = path.relative_to(ROOT).parts
        if any(part.startswith(".") or part in {"dist", "tools"} for part in rel_parts):
            continue
        files.append(path)
    return sorted(files)


def scan_format_strings() -> list[tuple[Path, int, str, str]]:
    """Return (file, line_no, bad_fragment, line_text) for unescaped `%` in format strings."""
    issues: list[tuple[Path, int, str, str]] = []
    for path in iter_gd_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        for line_no, line in enumerate(text.splitlines(), 1):
            stripped = line.lstrip()
            if stripped.startswith("#"):
                continue
            for match in FORMAT_CALL_RE.finditer(line):
                fmt = match.group(1)
                idx = 0
                while idx < len(fmt):
                    pos = fmt.find("%", idx)
                    if pos < 0:
                        break
                    tail = fmt[pos:]
                    spec = VALID_SPEC_RE.match(tail)
                    if spec:
                        idx = pos + len(spec.group(0))
                    else:
                        issues.append((path.relative_to(ROOT), line_no, tail[:16], line.strip()))
                        idx = pos + 1
    return issues


def find_godot(explicit: str | None) -> str | None:
    if explicit:
        return explicit
    env_bin = os.environ.get("GODOT_BIN")
    if env_bin and Path(env_bin).exists():
        return env_bin
    which_bin = shutil.which("godot") or shutil.which("godot4")
    if which_bin:
        return which_bin
    for candidate in DEFAULT_GODOT_PATHS:
        if Path(candidate).exists():
            return candidate
    return None


def run_godot_tests(godot_bin: str) -> list[str]:
    failures: list[str] = []
    for script in CORE_TESTS:
        print(f"[test] Running {script} ...")
        proc = subprocess.run(
            [godot_bin, "--headless", "--path", str(ROOT), "--script", script],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=120,
        )
        combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
        has_script_err = "SCRIPT ERROR:" in combined or "Parse Error:" in combined
        if proc.returncode != 0 or has_script_err:
            failures.append(script)
            print(f"[FAIL] {script} (exit={proc.returncode})")
            for line in combined.splitlines():
                if any(k in line for k in ("FAIL", "ERROR", "SCRIPT ERROR", "Parse Error")):
                    print("  " + line)
        else:
            last_lines = [l for l in combined.splitlines() if l.strip()]
            summary = last_lines[-1] if last_lines else "OK"
            print(f"[PASS] {script} -> {summary}")
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description="Run static checks and core Godot tests.")
    parser.add_argument("--static-only", action="store_true", help="Skip Godot test execution.")
    parser.add_argument("--godot", help="Explicit path to Godot console executable.")
    args = parser.parse_args()

    issues = scan_format_strings()
    if issues:
        print(f"[FAIL] Found {len(issues)} unescaped/invalid '%' format string(s):")
        for rel, line_no, frag, line_text in issues:
            print(f"  {rel}:{line_no} near '{frag}' -> {line_text}")
    else:
        print("[PASS] No unescaped/invalid '%' format strings found.")

    test_failures: list[str] = []
    if not args.static_only:
        godot_bin = find_godot(args.godot)
        if not godot_bin:
            print("[FAIL] Godot executable not found (set GODOT_BIN or pass --godot).")
            return 2
        test_failures = run_godot_tests(godot_bin)

    return 1 if (issues or test_failures) else 0


if __name__ == "__main__":
    sys.exit(main())
