#!/usr/bin/env python3
"""Compare only real native density-probe samples at identical output sizes."""
import argparse
import json
from pathlib import Path

_PREFIX = "GENESIS_DENSITY_SAMPLE "
_PHASES = (
    "window-897", "window-1366", "large-window", "maximized", "fullscreen", "return-window-897"
)


def samples(path):
    lines = path.read_text(encoding="utf-8").splitlines()
    if "GENESIS_DISPLAY_DENSITY_NATIVE_OK" not in lines:
        raise AssertionError(f"{path.name}: incomplete native probe")
    data = {}
    for line in lines:
        if not line.startswith(_PREFIX):
            continue
        item = json.loads(line[len(_PREFIX) :])
        phase = item["phase"]
        if phase in data:
            raise AssertionError(f"{path.name}: duplicate phase {phase}")
        data[phase] = item
    if tuple(data) != _PHASES:
        raise AssertionError(f"{path.name}: observed {tuple(data)}, expected {_PHASES}")
    return data


def near(old, new, key, epsilon=0.5):
    if abs(old[key] - new[key]) > epsilon:
        raise AssertionError(f"{old['phase']}: {key} drifted ({old[key]} to {new[key]})")


def layout_equal(old, new):
    for key in ("window_px", "logical", "world_rows", "settings_rows", "buffer", "cjk_coverage"):
        if old[key] != new[key]:
            raise AssertionError(f"{old['phase']}: {key} changed ({old[key]} to {new[key]})")
    for key in ("sidebar_px", "nav_pitch_px", "run_font_nominal_px", "scroll_px"):
        near(old, new, key)
    near(old, new, "factor", epsilon=0.0001)


def compare(baseline, candidate):
    for key in _PHASES:
        old, new = baseline[key], candidate[key]
        if old["window_px"] != new["window_px"]:
            raise AssertionError(f"{key}: use identical native physical dimensions")
        if any(abs(px - logical) > 1 for px, logical in zip(new["window_px"], new["logical"], strict=True)):
            raise AssertionError(f"{key}: logical size does not match native pixel geometry")
        if abs(new["factor"] - 1) > 0.0001 or new["run_font_nominal_px"] < 11:
            raise AssertionError(f"{key}: fixed native scale or legibility regressed")
        if old["cjk_coverage"] and not new["cjk_coverage"]:
            raise AssertionError(f"{key}: Traditional Chinese glyph coverage regressed")
        if min(new["run_target_px"]) < 29 or min(new["buffer"]) <= 2:
            raise AssertionError(f"{key}: Run hit target or scene framebuffer regressed")
        if key != "fullscreen" and abs(new["run_font_nominal_px"]-candidate["window-897"]["run_font_nominal_px"]) > 0.2:
            raise AssertionError(f"{key}: window resize affected text size")
        print(f"{key}: logical {old['logical']} → {new['logical']}; font {old['run_font_nominal_px']} → {new['run_font_nominal_px']}")
    layout_equal(candidate["window-897"], candidate["return-window-897"])
    smaller, larger = candidate["window-897"], candidate["large-window"]
    if any(b <= a for a,b in zip(smaller["logical"],larger["logical"],strict=True)):
        raise AssertionError("larger ordinary window did not expose more logical space")
    if larger["scroll_px"] <= smaller["scroll_px"]:
        raise AssertionError("larger ordinary window did not expose more content")
    print("GENESIS_DISPLAY_DENSITY_COMPARISON_OK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    compare(samples(args.baseline), samples(args.candidate))


if __name__ == "__main__":
    main()
