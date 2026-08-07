"""
Repository guardrail.

A public analytics repo fails in exactly two boring ways: someone pastes a
credential into a profile or a notebook, or someone commits the real account
identifier of the warehouse. Both are cheap to check and expensive to leak, so
they are checked on every push instead of being left to reviewer attention.

Exit code 1 on the first finding.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

# Quotes are optional on purpose. The first version of this file required them,
# which meant it did not match plain YAML (`password: hunter2`) - the single most
# likely way a credential actually reaches this repository. A guardrail that
# misses the common case is worse than no guardrail, because it produces
# confidence instead of attention.
CREDENTIAL_PATTERNS = [
    re.compile(r"(?i)\bpassword\s*[:=]\s*[\"']?[^\s\"'#]{3,}"),
    re.compile(
        r"(?i)\b(private_key|passphrase|secret|client_secret|access_token|api[_-]?key)"
        r"\s*[:=]\s*[\"']?[^\s\"'#]{8,}"
    ),
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(r"(?i)\bsnowflake_password\b"),
]

# Snowflake account locators look like abc12345.eu-central-1 / ORGNAME-ACCOUNT.
HOSTNAME_PATTERNS = [
    re.compile(r"(?i)[a-z0-9_-]{4,}\.[a-z]{2}-[a-z]+-\d\.snowflakecomputing\.com"),
    re.compile(r"(?i)\.snowflakecomputing\.com"),
    re.compile(r"(?i)\b(account|host|server_hostname)\s*[:=]\s*[\"']?[a-z0-9]{5,}[-.][a-z0-9_.-]+"),
]

ALLOWED_SUBSTRINGS = (
    "env_var(",          # templated, not a literal
    "example.invalid",   # placeholder domain reserved for documentation
    "YOUR_ACCOUNT",
    "<your-",            # placeholder in documentation
)

SKIP_DIRS = {".git", "target", "dbt_packages", "logs", "__pycache__"}

# The scanner must not scan itself: its own patterns would match.
SKIP_FILES = {"tools/check_no_secrets.py"}


def tracked_files() -> list[Path]:
    out = subprocess.run(
        ["git", "ls-files"], capture_output=True, text=True, check=False
    )
    if out.returncode == 0 and out.stdout.strip():
        return [Path(p) for p in out.stdout.splitlines()]
    return [
        p
        for p in Path(".").rglob("*")
        if p.is_file() and not SKIP_DIRS & set(p.parts)
    ]


def scan(patterns: list[re.Pattern[str]], label: str) -> int:
    findings = 0
    for path in tracked_files():
        if path.as_posix() in SKIP_FILES:
            continue
        if not path.is_file() or path.suffix in {".png", ".jpg", ".duckdb"}:
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        for n, line in enumerate(text.splitlines(), start=1):
            if any(a in line for a in ALLOWED_SUBSTRINGS):
                continue
            for pat in patterns:
                if pat.search(line):
                    print(f"{path}:{n}: {line.strip()[:120]}")
                    findings += 1
    return findings


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--hostnames", action="store_true")
    args = ap.parse_args()

    if args.hostnames:
        found = scan(HOSTNAME_PATTERNS, "warehouse identifier")
        kind = "warehouse identifiers"
    else:
        found = scan(CREDENTIAL_PATTERNS, "credential")
        kind = "credentials"

    if found:
        print(f"\nFAIL: {found} possible {kind} found.")
        return 1
    print(f"OK: no {kind} found in tracked files.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
