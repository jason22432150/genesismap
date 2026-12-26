"""Capture unedited framebuffer images of real abstract fantasy battles."""
import argparse
from pathlib import Path
import os
import subprocess
import tempfile
from run_client import ROOT, CLIENT, fetch_engine
from battle_probe import exercise_battle


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot")
    parser.add_argument("--output", type=Path, default=ROOT / "dist/battle-screens")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="genesismap-battle-frames-") as tmp:
        engine = args.godot or fetch_engine(Path(tmp), "Linux")
        env = dict(os.environ, HOME=tmp, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp,
                   XDG_CACHE_HOME=tmp, LIBGL_ALWAYS_SOFTWARE="1")
        def launch(ports):
            cmd = [engine, "--path", str(CLIENT), "--display-driver", "x11",
                   "--rendering-method", "gl_compatibility", "--audio-driver", "Dummy",
                   "--resolution", "1600x1000", "--script", str(ROOT / "tools/battle_game.gd"),
                   "--", *ports, str(args.output.resolve())]
            run = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                 text=True, errors="replace", timeout=240)
            print(run.stdout)
            run.check_returncode()
            if "SCRIPT ERROR:" in run.stdout or "GENESIS_BATTLE_REAL_MODELS_OK" not in run.stdout:
                raise RuntimeError("Actual Godot graphics run did not complete")
        exercise_battle(launch)


if __name__ == "__main__":
    main()
