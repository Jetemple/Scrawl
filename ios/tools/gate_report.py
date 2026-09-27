#!/usr/bin/env python3
"""v1 gate check over the iOS diagnostics log.

    make ios-diagnostics
    python3 ios/tools/gate_report.py .local/ios-diagnostics/diagnostics.jsonl --since 2026-10-01T15:00:00Z

Prints one row per check and exits 1 if any gated check fails. Times are UTC, as the app logs them.
"""

import argparse
import json
import statistics
import sys
from datetime import datetime


def parse_time(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def load(lines, since=None, until=None):
    events = []
    for line in lines:
        if not line.strip():
            continue
        event = json.loads(line)
        event["t"] = parse_time(event["t"])
        if since is not None and event["t"] < since:
            continue
        if until is not None and event["t"] > until:
            continue
        events.append(event)
    return events


def is_phase(event, *phases):
    return event["event"] == "phase" and event.get("phase") in phases


def release_to_text(events):
    """(clip seconds, ms from `transcribing` to the next `armed` or `idle`) per transcription.

    This is the app's share of release-to-text. The Darwin notification hops to and from the
    keyboard take milliseconds and are not in the log.
    """
    samples = []
    started, seconds = None, None
    for event in events:
        if is_phase(event, "transcribing"):
            started, seconds = event["t"], None
        elif event["event"] == "transcribed" and started is not None:
            seconds = event["seconds"]
        elif is_phase(event, "armed", "idle") and started is not None:
            if seconds is not None:
                samples.append((seconds, (event["t"] - started).total_seconds() * 1000))
            started, seconds = None, None
    return samples


def handoff_seconds(events):
    """Seconds from the keyboard opening `scrawl://arm` to the next recording start."""
    handoffs = []
    requested = None
    for event in events:
        if event["event"] == "armRequested" and event.get("source") == "keyboard":
            requested = event["t"]
        elif is_phase(event, "capturing") and requested is not None:
            handoffs.append((event["t"] - requested).total_seconds())
            requested = None
        elif is_phase(event, "idle"):
            requested = None
    return handoffs


def battery_drop(events):
    """Whole percentage points lost from the first reading to the last. iOS reports 5-point steps."""
    readings = [e["battery"] for e in events if e["event"] == "phase" and e.get("battery", -1) >= 0]
    if not readings:
        return None
    return round((readings[0] - readings[-1]) * 100)


def count(events, name):
    return sum(1 for e in events if e["event"] == name)


def gated(name, value, target, passed):
    return (name, value, target, "PASS" if passed else "FAIL")


def latency_check(name, latencies, target_ms):
    if not latencies:
        return gated(name, "no clips", f"<= {target_ms} ms", False)
    p50 = statistics.median(latencies)
    return gated(name, f"{p50:.0f} ms (n={len(latencies)})", f"<= {target_ms} ms", p50 <= target_ms)


def evaluate(events):
    samples = release_to_text(events)
    died = count(events, "diedWhileArmed")
    failed = count(events, "transcriptionFailed")
    background = sum(1 for e in events if is_phase(e, "transcribing") and e.get("appState") == "background")
    drop = battery_drop(events)
    handoffs = handoff_seconds(events)
    handoff = f"{statistics.median(handoffs):.1f} s (n={len(handoffs)})" if handoffs else "none"
    return [
        latency_check("release-to-text p50, clips under 10 s", [ms for s, ms in samples if s < 10], 1500),
        latency_check("release-to-text p50, clips 20-40 s", [ms for s, ms in samples if 20 <= s <= 40], 3000),
        gated("died while armed", str(died), "0", died == 0),
        gated("transcription failures", str(failed), "0", failed == 0),
        gated("background transcriptions", str(background), ">= 1", background >= 1),
        gated("battery drop", "no readings" if drop is None else f"{drop} pts", "<= 5 pts", drop is not None and drop <= 5),
        ("dictations", str(count(events, "transcribed")), "", "INFO"),
        ("no speech detected", str(count(events, "noSpeech")), "", "INFO"),
        ("mic lost", str(count(events, "lostMicrophone")), "", "INFO"),
        ("handoff p50, arm to recording", handoff, "", "INFO"),
    ]


def main(argv=None):
    parser = argparse.ArgumentParser(description="v1 gate check over the iOS diagnostics log.")
    parser.add_argument("log")
    parser.add_argument("--since", type=parse_time, help="UTC start, for example 2026-10-01T15:00:00Z")
    parser.add_argument("--until", type=parse_time, help="UTC end")
    args = parser.parse_args(argv)
    with open(args.log, encoding="utf-8") as handle:
        checks = evaluate(load(handle, args.since, args.until))
    width = max(len(name) for name, _, _, _ in checks)
    for name, value, target, result in checks:
        print(f"{result:<5} {name:<{width}}  {value:<18} {target}".rstrip())
    return 1 if any(result == "FAIL" for _, _, _, result in checks) else 0


if __name__ == "__main__":
    sys.exit(main())
