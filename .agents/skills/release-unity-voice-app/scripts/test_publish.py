import json
import plistlib
import unittest
from unittest.mock import patch

import publish


class ReleaseInfoTests(unittest.TestCase):
    def test_maintenance_tag_uses_its_own_layout(self):
        old = {"path": "Info.plist", "sha": "old"}
        new = {"path": "apps/macos/Info.plist", "sha": "new"}
        for entries, expected in [([old], "old"), ([new], "new"), ([new, old], "new")]:
            with self.subTest(entries=entries), patch.object(publish, "output") as output:
                output.side_effect = [json.dumps({"truncated": False, "tree": entries}), plistlib.dumps({}).decode()]
                publish.release_info("v1.1.1")
                self.assertEqual(output.call_args.args[2], f"repos/{publish.REPO}/git/blobs/{expected}")

    def test_incomplete_tree_cannot_establish_absence(self):
        tree = {"truncated": True, "tree": [{"path": "Info.plist", "sha": "old"}]}
        with patch.object(publish, "output", return_value=json.dumps(tree)) as output:
            with self.assertRaisesRegex(SystemExit, "Incomplete file list"):
                publish.release_info("v1.1.1")
            output.assert_called_once()
