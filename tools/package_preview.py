"""Build a self-contained native preview, smoke-test an unpacked copy, and print its checksum."""
import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request
import zipfile
from pathlib import Path

from exercise_debug_mcp import exercise as exercise_mcp
from run_client import CLIENT, HOSTS, RELEASE, ROOT, fetch_engine

LICENSES = {
    "LICENSE.txt": "b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80",
    "COPYRIGHT.txt": "54345b2362747231e34b138b191914b852d44f15443acff17f04a76d86a5c584",
}
PLATFORMS = {
    "x86_64-unknown-linux-gnu": ("Linux", "linux-x64"),
    "x86_64-pc-windows-msvc": ("Windows", "windows-x64"),
    "aarch64-apple-darwin": ("Darwin", "macos-arm64"),
    "x86_64-apple-darwin": ("Darwin", "macos-x64"),
}


# Source-style game packs keep reviewed runtime content, but not world data or
# developer/engine caches. Godot shaders are runtime dependencies of GDScript.
CLIENT_RESOURCE_SUFFIXES = frozenset({
    ".gd", ".gdshader", ".uid", ".tscn", ".godot", ".gdextension",
})


def copy_mcp_payload(root):
    """Copy the stdio client and consolidated operator guide into a preview."""
    out = root / "mcp"
    out.mkdir()
    shutil.copy2(ROOT / "tools/genesismap_mcp.py", out / "genesismap_mcp.py")
    shutil.copy2(ROOT / "docs/AI-GUIDE.md", out / "AI-GUIDE.md")


def process(args, cwd=ROOT):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def add_credits(folder, metadata):
    out = folder / "licenses"
    out.mkdir()
    shutil.copy2(ROOT / "LICENSE", out / "GenesisMap.txt")
    for name, digest in LICENSES.items():
        target = out / ("Godot-" + name)
        url = f"https://raw.githubusercontent.com/godotengine/godot/{RELEASE}/{name}"
        urllib.request.urlretrieve(url, target)
        if sha256(target) != digest:
            raise RuntimeError(f"Godot {name} checksum mismatch")
    records = []
    for package in metadata["packages"]:
        if package["source"] is None:
            continue
        name, version = package["name"], package["version"]
        root = Path(package["manifest_path"]).parent
        licenses = []
        candidates = set(
            p for p in root.iterdir() if p.is_file()
            and p.name.upper().startswith(("LICENSE", "LICENCE", "NOTICE", "COPYING"))
        )
        if package.get("license_file"):
            path = (root / package["license_file"]).resolve()
            if root.resolve() in path.parents and path.is_file():
                candidates.add(path)
        for source in sorted(candidates):
            filename = f"{name}-{version}-{source.name}"
            shutil.copy2(source, out / filename)
            licenses.append(filename)
        records.append({
            "name": name, "version": version,
            "license": package.get("license"),
            "license_files": licenses,
            "registry_source": f"https://crates.io/crates/{name}/{version}",
        })
    (out / "rust-licenses.json").write_text(
        json.dumps(records, indent=2) + "\n", encoding="utf-8"
    )


def copy_client_payload(game):
    # Resolve both paths: Windows TEMP can be an NTFS 8.3 alias (e.g.
    # RUNNER~1) and macOS may expose /var via a symlink.
    client_root = CLIENT.resolve()
    for name in process(["git", "ls-files", "client"]).splitlines():
        source = (ROOT / name).resolve()
        relative = source.relative_to(client_root)
        if relative.suffix not in CLIENT_RESOURCE_SUFFIXES:
            continue
        target = game / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)


def safe_env(temp):
    env = os.environ.copy()
    for name in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA"):
        env[name] = str(temp)
    temp.mkdir(exist_ok=True)
    return env


def engine_location(root, host):
    if host == "Darwin":
        return root / "engine/Godot.app/Contents/MacOS/Godot"
    return root / "engine" / ("Godot.exe" if host == "Windows" else "godot")


def install_launchers(root, host):
    if host == "Windows":
        (root / "Play-GenesisMap.cmd").write_text(
            '@echo off\r\n"%~dp0engine\\Godot.exe" --path "%~dp0game" %*\r\n',
            encoding="ascii", newline="",
        )
    else:
        cli = root / ("Play-GenesisMap.command" if host == "Darwin" else "play-genesismap.sh")
        engine = engine_location(root, host).relative_to(root).as_posix()
        cli.write_text(
            '#!/bin/sh\nset -eu\ncd "$(dirname "$0")"\nexec "./' + engine + '" --path "./game" "$@"\n',
            encoding="ascii", newline="\n",
        )
        cli.chmod(0o755)


def start(root, host, env, args, markers):
    # Execute the included engine with the same arguments used by the preview
    # launcher; no source tree, host Godot, cargo, or Python is needed for it.
    command = [str(engine_location(root, host)), "--path", str(root / "game")] + args
    result = subprocess.run(command, cwd=root, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, errors="replace", timeout=160)
    print(result.stdout, end="")
    if result.returncode != 0 or "SCRIPT ERROR:" in result.stdout or any(
        marker not in result.stdout.splitlines() for marker in markers
    ):
        raise RuntimeError("included native game failed packaged entry check")


def write_windows_zip(root, artifact):
    # ZIP's DOS time field cannot represent a timestamp from before 1980.
    # Godot and Cargo payloads may legitimately carry ancient mtimes; clamp
    # only archive metadata, not the file contents.
    with zipfile.ZipFile(artifact, "w", zipfile.ZIP_DEFLATED, compresslevel=6,
                         strict_timestamps=False) as archive:
        for path in sorted(root.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(root.parent))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=PLATFORMS, required=True)
    parser.add_argument("--output", default=ROOT / "dist", type=Path)
    # Local developers can reuse the same Godot executable already verified by
    # the entry smoke. CI does not use this escape hatch.
    parser.add_argument("--local-engine", type=Path)
    parser.add_argument("--mcp-render", action="store_true", help="Verify and capture actual viewport from unpacked package")
    args = parser.parse_args()
    host, label = PLATFORMS[args.target]
    expected_archs = {"x86_64-unknown-linux-gnu":{"AMD64","x86_64"},
                      "x86_64-pc-windows-msvc":{"AMD64","x86_64"},
                      "aarch64-apple-darwin":{"arm64","aarch64"},
                      "x86_64-apple-darwin":{"AMD64","x86_64"}}
    if platform.system() != host or platform.machine() not in expected_archs[args.target]:
        raise RuntimeError("preview must be built and tested on target architecture")
    subprocess.run(["cargo", "build", "--locked", "--release", "-p", "genesis-bridge"], cwd=ROOT, check=True)
    metadata = json.loads(
        process(["cargo", "metadata", "--locked", "--filter-platform", args.target, "--format-version", "1"])
    )
    head = process(["git","rev-parse","HEAD"])
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    slug = f"GenesisMap-preview-{label}-{head[:12]}"
    with tempfile.TemporaryDirectory(prefix="genesismap-preview-") as directory:
        tmp = Path(directory)
        engine_dir = tmp / "download"
        engine_dir.mkdir()
        engine = args.local_engine.resolve() if args.local_engine else Path(fetch_engine(engine_dir, host))
        root = tmp / slug
        (root / "engine").mkdir(parents=True)
        packaged = engine_location(root, host)
        if host == "Darwin":
            shutil.copytree(engine.parent.parent.parent, packaged.parent.parent.parent, symlinks=True)
        else:
            shutil.copy2(engine, packaged)
        game = root / "game"
        game.mkdir()
        copy_client_payload(game)
        dll = HOSTS[host][1]
        (game / "bin").mkdir()
        shutil.copy2(Path(metadata["target_directory"]) / "release" / dll, game / "bin" / dll)
        add_credits(root, metadata)
        install_launchers(root,host)
        copy_mcp_payload(root)
        (root / "BUILD.json").write_text(
            json.dumps({"commit":head,"target":args.target,"godot":RELEASE,"status":"preview"}, indent=2)+"\n",
            encoding="utf-8",
        )
        (root / "START-HERE.md").write_text(
            "# GenesisMap P06 預覽\n\n先將整包解壓，保留資料夾結構。\n\n"
            "- Windows：執行 Play-GenesisMap.cmd。\n"
            "- macOS：執行 Play-GenesisMap.command。\n"
            "- Linux：執行 ./play-genesismap.sh。\n\n"
            "不需要 Rust、Python、另裝 Godot 或伺服器。這是 Actions 測試包，不是正式簽署發行。"
            "請從對應的 GitHub Actions Run 下載並核對外部 SHA-256 檔。\n\n"
            "AI 查修請看 mcp/AI-GUIDE.md：設定 → 進階啟用並配對，未啟用不開服務。使用 MCP 才需要 Python 3.9+。\n\n"
            "想先學操作，按「開始練習」；也可隨時從「更多 → 教學」開啟。"
            "練習不改動原世界或存檔。預設用離線規則，不需要模型 API Key。\n\n"
            "## Windows 自架模型\n\n"
            "在「上帝模式 → 更多 → AI」可讓單條無金鑰連線使用 Windows Tailscale；"
            "需確認兩台電腦登入同一 Tailnet，網址為該主機 Tailscale IPv4 加上 /v1/chat/completions。 "
            "請不要為此對外開放模型埠。普通遠端連線仍需 HTTPS；AI 預設維持離線。\n\n"
            "## 看地圖\n\n"
            "- 預設在 3D 看整個世界。「顯示全圖」會在同一張 3D 地圖平順拉遠；用「2D 全圖」可另開北方朝上的平面圖。\n"
            "- 在 3D 按住中鍵或右鍵拖曳可平移；在觀察者、上帝或檢視工具也能用左鍵拖曳。"
            "使用編輯工具時，左鍵仍用於原本的選取或編輯。\n"
            "- 3D 滾輪以游標下方地形平順縮放，不會重新選格。2D 可按「查看細節」或雙擊／向上滾動回到 3D。\n\n"
            "## 看居民\n\n"
            "- 按「查看細節」後，用滾輪拉近居民；或在「觀察」或「居民」選一位追蹤，直接拉近到對方。\n"
            "- 四種族近看有不同面部、髮型與衣飾；居民會依原生狀態走路、採集、工作、進食或休息。"
            "暫停時不會繼續動；遠景保留簡化標記，金色環標出追蹤對象。\n"
            "- 時間、模式、設定在上方；載入世界或進入示範不會自動切換目前模式。地圖編輯時，請自行切到觀察者或上帝模式再執行。\n"
            "- 左側遊戲控制只展開當前分類；「設定」或「更多」開啟固定地圖的獨立設定中心。\n"
            "- 右側卡片只在選中項目時出現，可按 × 或 Esc 關閉。需要大字可用上方「設定」。\n"
            "- 「設定 → 顯示 → 畫面解析度」可選支援的 1080p、1440p、4K 或原生全螢幕。最大化／全螢幕保留更多介面空間；字級仍可另調。"
            "選「恢復自動畫面」可退回一般視窗，不影響存檔。\n"
            "- 想新增角色：切「上帝模式」，在陸地按一下右鍵，選「新增角色」再選種族。"
            "3D 按住右鍵拖曳仍是平移。\n\n"
            "新生成的地圖預設使用較大片的連續地形；舊存檔地形不會被改寫。\n\n"
            "使用 llama.cpp 時可在 AI 連線設定勾選「llama.cpp 相容模式」；其他服務保留預設。Tailscale HTTP 仍須路由驗證、不得填金鑰。\n\n"
            "若將模型指派給特定居民，執行並拉近 3D，即可看到頭頂的 AI 狀態。遠景、屋內或標籤重疊時請用居民追蹤。狀態是遊戲驗證的動作，不是模型推理文字。\\n\\n"
            "## 建築占地與舊存檔\n\n"
            "- 上帝模式 → 左側「建造」，點選建築左上角（地圖座標往東與往南增長），再送出。"
            "聚落、住宅、工坊、新建倉庫 2×2；舊存檔的倉庫保留 2×1，營地與資源仍是 1×1。可點占地內任一格，按「近看物件」。\n"
            "- 舊共用據點只顯示一棟主要建築，選取後仍可查看同格內的全部設施；舊位置不會搬動。\n"
            "- 3D 營地的戶外居民保持正常大小；「居民 → 居民追蹤」的對象進入有占地的建築時，屋頂會標「屋內」。\n"
            "- 多格占地自 v8 起記錄；若要回舊預覽，請先備份 Windows 的 `%APPDATA%\\GenesisMap`，"
            "以免舊版無法讀取新寫入的手動存檔或自動存檔。\n\n"
            "## 有限生態與居民自治\n\n"
            "- 新世界預設有可採完的自然樹、野果及野生動物棲地；耗盡後按遊戲步數慢慢恢復。"
            "顯示的動物代表棲地資源，還不是會四處移動的個體。3D 拉近、點地塊查看剩餘份數。\n"
            "- 切地圖編輯或上帝模式，從「更多 → 世界」開啟生態生活示範，再按執行觀察自主採集、建住所和工作。"
            "裝備只是有限的遊戲庫存，可到「部落 → 經濟」查看。"
            "舊世界保持原樣，可暫停後在「更多 → 世界」手動啟用自然生態。\n"
            "- 此版可讀 v1～v18；新寫入的快照為 v19，保留既有地形、居民食物與探索記憶和倉庫尺寸；原自然資源耗盡轉為無固定冷卻的區域隨機生成。較舊版本無法讀 v19；升級前備份手動與自動存檔。\n",
            encoding="utf-8",
        )
        save_env = safe_env(tmp / "saves")
        start(root,host,save_env,["--headless","--editor","--import"],[])
        # Only the GDExtension index is needed by this source-style project
        # for clean starts. Editor layout, shader caches and test saves are not delivered.
        index = game / ".godot/extension_list.cfg"
        if not index.is_file():
            raise RuntimeError("missing native extension index")
        contents = index.read_text(encoding="utf-8")
        if "res://bridge.gdextension" not in contents or "/" in contents.replace("res://bridge.gdextension",""):
            raise RuntimeError("unexpected extension records in packaged preview")
        shutil.rmtree(game / ".godot")
        index.parent.mkdir()
        index.write_text(contents, encoding="utf-8")
        if host == "Windows":
            artifact = output / (slug + ".zip")
            write_windows_zip(root, artifact)
            verify = tmp / "unpacked"
            with zipfile.ZipFile(artifact) as archive:
                if archive.testzip() is not None:
                    raise RuntimeError("preview ZIP integrity")
                archive.extractall(verify)
        else:
            artifact = output / (slug + ".tar.gz")
            with tarfile.open(artifact,"w:gz",compresslevel=6) as archive:
                archive.add(root,arcname=slug)
            verify = tmp / "unpacked"
            with tarfile.open(artifact) as archive:
                archive.extractall(verify,filter="data")
        unpacked = verify / slug
        start(unpacked,host,safe_env(tmp / "verify-saves"),["--headless","--","--genesis-smoke"],
              ["GENESIS_SMOKE_OK", "GENESIS_PLAYABLE_UI_OK", "GENESIS_TUTORIAL_UI_OK", "GENESIS_CIVILIZATION_UI_OK", "GENESIS_BATTLE_VISUAL_OK",
               "GENESIS_OVERVIEW_UI_OK", "GENESIS_CONTINUOUS_ATLAS_UI_OK",
               "GENESIS_CAMERA_MOTION_UI_OK", "GENESIS_DISPLAY_DENSITY_UI_OK",
               "GENESIS_RESIDENT_INDOOR_UI_OK", "GENESIS_LLAMA_CPP_PROFILE_UI_OK",
               "GENESIS_RESIDENT_AI_STATUS_UI_OK",
               "GENESIS_RESIDENT_MODELS_UI_OK", "GENESIS_TILE_SELECTION_UI_OK",
               "GENESIS_CONTEXT_SPAWN_UI_OK", "GENESIS_BIOME_GENERATION_UI_OK",
               "GENESIS_OBJECT_MODELS_UI_OK", "GENESIS_BUILDING_FOOTPRINTS_UI_OK",
               "GENESIS_RENEWABLE_ECOLOGY_UI_OK", "GENESIS_CLEAR_HUD_UI_OK",
               "GENESIS_ARTICULATED_RESIDENTS_UI_OK", "GENESIS_NATIVE_DISPLAY_UI_OK",
               "GENESIS_FULLSCREEN_TYPOGRAPHY_UI_OK", "GENESIS_RESIDENTIAL_EXPANSION_UI_OK",
               "GENESIS_MODE_CONTINUITY_UI_OK", "GENESIS_BUILDING_SCALE_UI_OK", "GENESIS_TAILNET_PROFILE_UI_OK"])
        exercise_mcp(str(engine_location(unpacked,host)),render=args.mcp_render,
                     shot=output/"mcp-viewport.png" if args.mcp_render else None,
                     project=unpacked/"game",bridge=unpacked/"mcp/genesismap_mcp.py")
        (output / (artifact.name + ".sha256")).write_text(
            f"{sha256(artifact)}  {artifact.name}\n", encoding="ascii"
        )
        print(f"GENESIS_PACKAGED_OK {artifact.name}")


if __name__=="__main__":
    main()
