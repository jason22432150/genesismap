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
    for key in ("window-897", "window-1366", "large-window", "return-window-897"):
        layout_equal(baseline[key], candidate[key])
    for key in ("maximized", "fullscreen"):
        old, new = baseline[key], candidate[key]
        if old["window_px"] != new["window_px"]:
            raise AssertionError(f"{key}: use identical native physical dimensions")
        for size_key in ("sidebar_px", "nav_pitch_px"):
            if new[size_key] >= old[size_key] * 0.90:
                raise AssertionError(f"{key}: {size_key} did not stop growing with the canvas")
        if new["run_font_nominal_px"] < 11 or new["run_font_nominal_px"] >= old["run_font_nominal_px"]:
            raise AssertionError(f"{key}: text should be smaller but still legible")
        if old["cjk_coverage"] and not new["cjk_coverage"]:
            raise AssertionError(f"{key}: Traditional Chinese glyph coverage regressed")
        old_rows = len(old["world_rows"]) + len(old["settings_rows"])
        new_rows = len(new["world_rows"]) + len(new["settings_rows"])
        if new_rows <= old_rows or new["scroll_px"] <= old["scroll_px"] + 10:
            raise AssertionError(f"{key}: fewer controls are clipped at the same physical size")
        if any(end < start for start, end in zip(old["buffer"], new["buffer"], strict=True)):
            raise AssertionError(f"{key}: actual 3D image lost pixels")
        if min(new["run_target_px"]) < 29:
            raise AssertionError(f"{key}: fixed Run hit target is too small")
        print(
            f"{key} {new['window_px']}: sidebar {old['sidebar_px']:.1f} → {new['sidebar_px']:.1f}px, "
            f"navigation {old['nav_pitch_px']:.1f} → {new['nav_pitch_px']:.1f}px, "
            f"whole controls {old_rows} → {new_rows}, native atlas {old['buffer']} → {new['buffer']}"
        )
    print("GENESIS_DISPLAY_DENSITY_COMPARISON_OK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    compare(samples(args.baseline), samples(args.candidate))


if __name__ == "__main__":
    main()
