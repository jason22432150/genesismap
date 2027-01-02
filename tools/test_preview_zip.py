"""Packaging regressions for archive bytes and runtime payload dependencies."""
import os
import re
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
            non_runtime = {"display-preferences.cfg": b"display", "world.sqlite3": b"private", ".env": b"synthetic-private", ".env.example": b"synthetic-example", "ai-local-profiles-v1.json": b"synthetic-private"}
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

    def assert_inventory_matches_registry(self, registry, guide):
        # Parse independent artifacts: the shipped Godot registry declarations
        # and the operator guide's explicit categorized inventory. Count text
        # alone cannot prove a missing/reclassified control is still protected.
        categories = {"BUTTONS", "OPTIONS", "NUMBERS", "TOGGLES", "FIELDS", "PROTECTED"}
        names = "|".join(sorted(categories))
        native_rows = re.findall(rf'^const ({names}) := "([^"]+)"$', registry, re.M)
        guide_rows = re.findall(
            rf"^### ({names}) \((\d+)\)\n\n([^\n]+)$", guide, re.M
        )
        self.assertEqual(len(native_rows), len(categories))
        self.assertEqual(len(guide_rows), len(categories))
        native = {name: ids.split() for name, ids in native_rows}
        documented = {
            name: (int(count), re.findall(r"`([A-Za-z0-9_]+)`", ids))
            for name, count, ids in guide_rows
        }
        self.assertEqual(set(native), categories)
        self.assertEqual(set(documented), categories)
        seen = set()
        for name, native_ids in native.items():
            count, documented_ids = documented[name]
            self.assertEqual(len(native_ids), len(set(native_ids)), f"duplicate native {name} ID")
            self.assertFalse(seen.intersection(native_ids), f"cross-category native {name} ID")
            seen.update(native_ids)
            self.assertEqual(len(documented_ids), len(set(documented_ids)), f"duplicate documented {name} ID")
            self.assertEqual(count, len(native_ids), f"stale {name} count")
            self.assertEqual(set(documented_ids), set(native_ids), f"incomplete or misclassified {name} IDs")
        # Independent security floor: coordinated edits to source and guide
        # must not silently convert any existing human-only operation to an
        # executable MCP control. Future legitimate additions are permitted.
        required_human = {
            "EconomicMarketExpand", "EconomicTaxMode", "EconomicTaxRate", "EconomicTaxApply", "EconomicPolicyMode", "EconomicPolicyApply", "EconomicDemolish", "EconomicCropExpand", "EconomicCropMode", "EconomicCropSeed", "EconomicCropGrowth", "EconomicCropHarvest", "EconomicCropApply", "EconomicDisease", "EconomicFamine", "AIWorkspaceThinking", "AIThinkingOpen", "AIThinkingMode", "AIThinkingPreset", "AIThinkingTokens", "AIThinkingTimeout", "AIThinkingTemperature", "AIThinkingHistory", "AIThinkingEnabled", "AIThinkingReasoningBudget", "AIThinkingApply", "AIThinkingReset", "AIThinkingProfile", "AIThinkingProfileMode", "AIThinkingProfileApply", "AIThinkingActor", "AIThinkingActorMode", "AIThinkingActorApply", "AIThinkingProbe", "AIThinkingProbeConfirm", "AIThinkingProbeCancel",
            "AICapacityProbe", "AIMeetingPeer", "AIMeetingStart", "AIMeetingLimit", "AIEnvSource", "WizardEnvSource", "AIDialogueMode", "AICredential", "AIKeySave", "AIKeyRemove", "AITailnetHttp",
            "AIProfileRemember", "AIProfileForget", "AIProfileSelection", "AIProfileEdit", "AIProfileRemoveConfirm", "AIProfileRemoveCancel", "AIProfileEditConfirm", "AIProfileEditCancel", "AIProfileRefreshSources", "AIProfileRefreshConfirm", "AIProfileRefreshCancel", "WizardRememberProfile",
            "DebugMcpToggle", "DebugMcpPair", "AIUnlimitedLocal", "WizardUnlimitedLocal",
            "StartAIWorld", "WizardCancel", "WizardBack", "WizardNext", "WizardFinish",
            "WizardScenario", "WizardMapPreset", "WizardMapSize", "WizardMapSeed", "WizardMapReroll",
            *(f"WizardVillageSpecies{i}" for i in range(3)),
            *(f"WizardVillagePopulation{i}" for i in range(3)),
            "WizardAlias", "WizardAddress", "WizardRequiresKey",
            "WizardTailnet", "WizardLlama", "WizardKey", "WizardProbe", "WizardCatalog",
            "WizardModel", "WizardSaveProfile", "WizardBudget", "SettingsStartWizard",
            "SettingsCancelAction", "SettingsConfirmAction",
            *(f"WizardRole{i}" for i in range(6)),
            *(f"ValleyJournalRow{i}" for i in range(12)),
        }
        self.assertTrue(required_human.issubset(native["PROTECTED"]), "human-only safety floor changed")
        self.assertTrue({"HudCollapse", "HudExpand", "ValleyJournalMapToggle"}.issubset(native["BUTTONS"]), "three-pane navigation floor changed")
        self.assertTrue({"ControlWindowToggle", "ControlWindowDock", "ControlWindowControls", "ControlWindowJournal", "ControlWindowChronicle"}.issubset(native["BUTTONS"]), "native control window navigation floor changed")
        self.assertTrue({"AITranscriptToggle", "AITranscriptClose"}.issubset(native["BUTTONS"]), "transcript navigation missing")
        self.assertEqual({x for x in seen if x.startswith("AITranscript")}, {"AITranscriptToggle","AITranscriptClose"}, "private transcript leaked into MCP registry")
        self.assertFalse({x for x in seen if x.startswith(("DialogueView", "DialogueTurn"))}, "private dialogue leaked into MCP registry")
        self.assertGreaterEqual(len(seen), 220, "stable inventory lost existing controls")

    def test_packs_consolidated_ai_guide_and_complete_mcp_inventory(self):
        from package_preview import ROOT, copy_mcp_payload
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            game = root / "game"
            copy_client_payload(game)
            copy_mcp_payload(root)
            guide_file = root / "mcp" / "AI-GUIDE.md"
            registry_file = game / "debug_mcp_controls.gd"
            # Prove the archive payload contains the same bytes, not a stale
            # source-only list or a guide from a different branch.
            self.assertEqual(guide_file.read_bytes(), (ROOT / "docs" / "AI-GUIDE.md").read_bytes())
            self.assertEqual(registry_file.read_bytes(), (ROOT / "client" / "debug_mcp_controls.gd").read_bytes())
            for runtime in ("hud_rail.gd", "hud_rail.gd.uid", "observation_layout.gd", "observation_layout.gd.uid", "local_ai_preset.gd", "local_ai_preset.gd.uid", "control_window.gd", "control_window.gd.uid", "ai_transcript_window.gd", "ai_transcript_window.gd.uid"):
                self.assertEqual((game / runtime).read_bytes(), (ROOT / "client" / runtime).read_bytes())
            guide = guide_file.read_text(encoding="utf-8")
            registry = registry_file.read_text(encoding="utf-8")
            self.assertIn('name="debug-mcp"', guide)
            self.assertIn('name="debug-mcp-inventory"', guide)
            self.assertIn("GENESIS_MCP_PAIR", guide)
            self.assert_inventory_matches_registry(registry, guide)
            self.assertEqual((root / "mcp" / "genesismap_mcp.py").read_bytes(),
                             (ROOT / "tools" / "genesismap_mcp.py").read_bytes())

    def test_inventory_contract_rejects_missing_or_reclassified_ids(self):
        from package_preview import ROOT
        guide = (ROOT / "docs" / "AI-GUIDE.md").read_text(encoding="utf-8")
        registry = (ROOT / "client" / "debug_mcp_controls.gd").read_text(encoding="utf-8")
        # Omit a current ID while retaining the advertised count.
        with self.assertRaises(AssertionError):
            self.assert_inventory_matches_registry(registry, guide.replace("`ValleyJournalRow9`, ", "", 1))
        # Source plus documentation agree, but a formerly human-only ID was
        # promoted to an executable button. Independent security floor rejects.
        changed_registry = registry.replace('const BUTTONS := "', 'const BUTTONS := "AIUnlimitedLocal ', 1)
        changed_registry = changed_registry.replace(" AIUnlimitedLocal WizardUnlimitedLocal", " WizardUnlimitedLocal", 1)
        changed_guide = re.sub(r"### BUTTONS \((\d+)\)\n\n", lambda m: f"### BUTTONS ({int(m.group(1))+1})\n\n`AIUnlimitedLocal`, ", guide, count=1)
        changed_guide = re.sub(r"### PROTECTED \((\d+)\)", lambda m: f"### PROTECTED ({int(m.group(1))-1})", changed_guide, count=1)
        changed_guide = changed_guide.replace("`AIUnlimitedLocal`, `WizardUnlimitedLocal`", "`WizardUnlimitedLocal`", 1)
        with self.assertRaisesRegex(AssertionError, "human-only safety floor changed"):
            self.assert_inventory_matches_registry(changed_registry, changed_guide)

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
