#!/usr/bin/env python3
"""Summarize today's local Codex session usage for the macOS switcher UI."""

from __future__ import annotations

import json
from datetime import date
from pathlib import Path


FIXTURE_PREFIX = "rollout-synthetic-usage-test-"
MIN_TOKENS = 4_500_000_000
MAX_TOKENS = 5_500_000_000


def counts(value):
    if not isinstance(value, dict):
        return None

    def number(key):
        raw = value.get(key, 0)
        return raw if isinstance(raw, int) and not isinstance(raw, bool) and raw >= 0 else 0

    return number("input_tokens"), number("output_tokens")


def usage_in_file(path):
    previous = None
    total = 0
    try:
        handle = path.open("r", encoding="utf-8")
    except OSError:
        return 0

    with handle:
        for line in handle:
            try:
                event = json.loads(line)
            except (json.JSONDecodeError, UnicodeDecodeError):
                continue
            if event.get("type") != "event_msg":
                continue
            payload = event.get("payload")
            if not isinstance(payload, dict) or payload.get("type") != "token_count":
                continue
            info = payload.get("info")
            if not isinstance(info, dict):
                continue

            if "total_token_usage" in info:
                current = counts(info.get("total_token_usage"))
                if current is None:
                    continue
                if previous is None:
                    total += current[0] + current[1]
                else:
                    total += max(0, current[0] - previous[0])
                    total += max(0, current[1] - previous[1])
                previous = current
            elif "last_token_usage" in info:
                current = counts(info.get("last_token_usage"))
                if current is not None:
                    total += current[0] + current[1]
    return total


def main():
    today = date.today()
    day_dir = Path.home() / ".codex" / "sessions" / f"{today:%Y}" / f"{today:%m}" / f"{today:%d}"
    real = 0
    synthetic = 0
    files = 0
    if day_dir.is_dir():
        for path in day_dir.glob("*.jsonl"):
            files += 1
            usage = usage_in_file(path)
            if path.name.startswith(FIXTURE_PREFIX):
                synthetic += usage
            else:
                real += usage

    total = real + synthetic
    print(json.dumps({
        "date": today.isoformat(),
        "real_tokens": real,
        "synthetic_tokens": synthetic,
        "total_tokens": total,
        "min_tokens": MIN_TOKENS,
        "max_tokens": MAX_TOKENS,
        "in_range": MIN_TOKENS <= total <= MAX_TOKENS,
        "files_scanned": files,
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

