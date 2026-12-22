import importlib.util
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
HOOK = ROOT / "ci_scripts" / "ci_pre_xcodebuild.sh"
SPEC = importlib.util.spec_from_file_location("marketing_capture", ROOT/"ci_scripts"/"marketing_capture.py")
capture = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(capture)


class MarketingCaptureContracts(unittest.TestCase):
    def test_cloud_recognized_scheme_selects_only_capture_without_archiving(self):
        directory = ROOT / "Homestead.xcodeproj" / "xcshareddata" / "xcschemes"
        cloud = ET.parse(directory / "Homestead.xcscheme").getroot()
        native = ET.parse(directory / "Homestead Marketing Capture.xcscheme").getroot()
        def selection(scheme):
            targets = scheme.findall("./TestAction/Testables/TestableReference")
            return [(target.find("BuildableReference").get("BlueprintName"),
                     [test.get("Identifier") for test in target.findall("./SelectedTests/Test")])
                    for target in targets]
        self.assertEqual(selection(cloud), selection(native))
        self.assertEqual(selection(cloud), [
            ("HomesteadUITests", ["MarketingCaptureTests/testCaptureFictionalListing()"])
        ])
        self.assertTrue(all(entry.get("buildForArchiving") == "NO"
                            for entry in cloud.findall("./BuildAction/BuildActionEntries/BuildActionEntry")))
        self.assertIsNone(cloud.find("ArchiveAction"))

    def test_approved_profile_scene_coverage(self):
        five = set(capture.SCENES)
        self.assertEqual(len(five), 5)
        self.assertEqual(set(capture.PROFILES["iphone-18-pro"][-1]), five)
        self.assertEqual(set(capture.PROFILES["ipad-13-m5"][-1]), five)
        inner = set(capture.PROFILES["duo-inner"][-1])
        outer = set(capture.PROFILES["duo-outer"][-1])
        self.assertEqual(inner | outer, five)
        self.assertFalse(inner & outer)

    def test_exact_device_and_runtime_required(self):
        row = {"udid": "known", "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"}
        inventory = {"devices": {capture.RUNTIME: [row]}}
        self.assertIs(capture.verify_device(inventory, "known", "ipad-13-m5"), row)
        with self.assertRaises(ValueError):
            capture.verify_device(inventory, "known", "duo-inner")
        with self.assertRaises(ValueError):
            capture.verify_device(inventory, "another", "ipad-13-m5")

    def test_ignores_ineligible_workflow_even_if_capture_flag_is_set(self):
        for action, workflow, flag in (
            ("archive", "Homestead Marketing Capture (Private)", "1"),
            ("test-without-building", "TestFlight", "1"),
            ("test-without-building", "Homestead Marketing Capture (Private)", "0"),
        ):
            with self.subTest(action=action, workflow=workflow, flag=flag):
                result = subprocess.run(["/bin/bash", str(HOOK)], env={
                    "PATH": "", "CI_XCODEBUILD_ACTION": action,
                    "CI_WORKFLOW": workflow, "HOMESTEAD_MARKETING_CAPTURE": flag,
                }, capture_output=True)
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stderr, b"")

    def test_cloud_export_cannot_be_labeled_without_apple_run_id(self):
        with self.assertRaisesRegex(ValueError, "Apple CI build"):
            capture.export("ipad-13-m5", Path("missing"), Path("missing"), "a"*40, "both",
                           "xcode-cloud-native", None)

    def test_png_dimension_and_request_parser_fail_closed(self):
        header = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"
        png = header + struct.pack(">II", 2752, 2064)
        capture.verify_png(png, (2752, 2064))
        with self.assertRaises(ValueError):
            capture.verify_png(png, (2064, 2752))
        nonce = "ABCDABCD-ABCD-ABCD-ABCD-ABCDABCDABCD"
        self.assertEqual(capture.parse_request(f"dark welcome {nonce}\n", "duo-outer"), ("dark", "welcome", nonce))
        for z in (f"dark history {nonce}\n", f"dark welcome ../../tmp/{nonce}\n"):
            with self.assertRaises(ValueError):
                capture.parse_request(z, "duo-outer")

    def test_attachment_path_and_duplicates_guarded(self):
        base = {"suggestedHumanReadableName": "homestead-marketing-dark-home_0_ABC.png",
                "exportedFileName": "../outside.png"}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaises(ValueError):
                capture.unique_attachment_sources([{"attachments": [base]}], root, "ipad-13-m5")
            base["exportedFileName"] = "test.png"
            with self.assertRaises(ValueError):
                capture.unique_attachment_sources([{"attachments": [base, base]}], root, "ipad-13-m5")


if __name__ == "__main__":
    unittest.main()
