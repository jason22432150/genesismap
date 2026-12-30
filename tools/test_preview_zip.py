"""Packaging regressions for archive bytes and runtime payload dependencies."""
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from package_preview import copy_client_payload, write_windows_zip


class PreviewArchiveTests(unittest.TestCase):
    def test_packs_shader_without_packing_local_preferences_or_worlds(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "client"
            game = root / "packaged-game"
            (source / "materials").mkdir(parents=True)
            runtime = {
                "pilot.gd": b'const Shader = preload("res://materials/motion.gdshader")',
                "materials/motion.gdshader": b"shader_type spatial;\n",
                "materials/motion.gdshader.uid": b"uid://test-motion\n",
            }
            non_runtime = {"display-preferences.cfg": b"display", "world.sqlite3": b"private"}
            for name, data in (runtime | non_runtime).items():
                (source / name).write_bytes(data)
            files = "\n".join(f"client/{path}" for path in runtime | non_runtime)
            # Exercise normalization rather than relying on the lexical
            # spelling of the temp root (like Windows short paths).
            aliased_client = source / "materials" / ".."
            with patch("package_preview.ROOT", root), patch("package_preview.CLIENT", aliased_client), patch(
                "package_preview.process", return_value=files
            ):
                copy_client_payload(game)
            packaged = {p.relative_to(game).as_posix() for p in game.rglob("*") if p.is_file()}
            self.assertEqual(packaged, set(runtime))
            for name, data in runtime.items():
                self.assertEqual((game / name).read_bytes(), data)

    def test_packs_consolidated_ai_guide_and_complete_mcp_inventory(self):
        from package_preview import copy_mcp_payload
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            copy_mcp_payload(root)
            guide = (root / "mcp" / "AI-GUIDE.md").read_text(encoding="utf-8")
            self.assertIn('name="debug-mcp"', guide)
            self.assertIn('name="debug-mcp-inventory"', guide)
            self.assertIn("GENESIS_MCP_PAIR", guide)
            self.assertIn("PROTECTED (6)", guide)
            self.assertTrue((root / "mcp" / "genesismap_mcp.py").is_file())

    def test_timestamp_normalized_preserving_every_byte(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "GenesisMap-preview"
            root.mkdir()
            wrapped = root / "example.bin"
            source = b"\x00\x01unchanged\xff"
            wrapped.write_bytes(source)
            os.utime(wrapped, (100000000, 100000000))  # 1973, supported by NTFS
            artifact = Path(temp) / "preview.zip"
            write_windows_zip(root, artifact)
            with zipfile.ZipFile(artifact) as archive:
                item = archive.getinfo("GenesisMap-preview/example.bin")
                self.assertEqual(item.date_time[0], 1980)
                self.assertEqual(archive.read(item), source)
                self.assertIsNone(archive.testzip())


if __name__ == "__main__":
    unittest.main()
