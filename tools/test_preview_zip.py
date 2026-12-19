"""Regression for archives containing shipped files with pre-DOS timestamps."""
import os
import tempfile
import unittest
import zipfile
from pathlib import Path

from package_preview import write_windows_zip


class PreviewArchiveTests(unittest.TestCase):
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
