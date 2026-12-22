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

    # The pre-test hook is also the runtime gate: Apple only starts the
    # native bridge on one intentionally configured device and appearance.
    MATRIX = (
        ("Marketing Matrix iPhone (Private)", "iphone-18-pro", "iPhone 18 Pro", None, "both"),
        ("Marketing Matrix iPad (Private)", "ipad-13-m5", "iPad Pro 13-inch (M5)", "dark", "dark"),
        ("Marketing Matrix Duo Folded (Private)", "duo-outer", "iPhone Duo", "dark", "dark"),
        ("Marketing Matrix Duo Unfolded (Private)", "duo-inner", "iPhone Duo", "dark", "dark"),
    )

    def run_hook(self, workflow, profile, device, appearance, **changes):
        env = {
            "PATH": "", "CI_XCODEBUILD_ACTION": "test-without-building",
            "CI": "TRUE", "CI_BRANCH": "arc/homestead-marketing-capture",
            "CI_WORKFLOW": workflow, "HOMESTEAD_MARKETING_CAPTURE": "1",
            "CI_TEST_DESTINATION_RUNTIME": "iOS 27.3",
            "CI_TEST_DESTINATION_UDID": "B6C51E80-FC7B-470A-BD38-A4E8817E9A66",
            "CI_TEST_DESTINATION_DEVICE_TYPE": device,
            "HOMESTEAD_MARKETING_PROFILE": profile,
        }
        if appearance is not None:
            env["HOMESTEAD_MARKETING_APPEARANCE"] = appearance
        for key, value in changes.items():
            if value is None:
                env.pop(key, None)
            else:
                env[key] = value
        # Validate the actual hook without spawning a simulator bridge.
        return subprocess.run(["/bin/bash", str(HOOK), "--validate-only"],
                              env=env, capture_output=True)

    def test_fixed_matrix_accepts_only_intended_destination_and_appearance(self):
        for workflow, profile, device, appearance, resolved_appearance in self.MATRIX:
            with self.subTest(workflow=workflow):
                result = self.run_hook(workflow, profile, device, appearance)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.decode(), f"{profile} {resolved_appearance}\n")
                self.assertEqual(result.stderr, b"")

    def test_ipad_accepted_memory_variant_device_names(self):
        workflow, profile, device, appearance, resolved_appearance = self.MATRIX[1]
        for variant in ("(12GB)", "(16GB)"):
            result = self.run_hook(workflow, profile, f"{device} {variant}", appearance)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.decode(), f"{profile} {resolved_appearance}\n")

    def test_matrix_rejects_misconfigured_native_inputs(self):
        for workflow, profile, device, appearance, _ in self.MATRIX:
            for overrides in (
                {"CI": None},
                {"CI": "true"},
                {"CI": "FALSE"},
                {"CI_BRANCH": None},
                {"CI_BRANCH": "main"},
                {"CI_BRANCH": "arc/homestead-marketing-capture-copy"},
                {"CI_BRANCH": "refs/heads/arc/homestead-marketing-capture"},
                {"HOMESTEAD_MARKETING_PROFILE": None},
                {"HOMESTEAD_MARKETING_PROFILE": "duo-inner" if profile == "duo-outer" else "duo-outer"},
                {"CI_TEST_DESTINATION_DEVICE_TYPE": "iPad Pro 13-inch (M5)" if device == "iPhone Duo" else "iPhone Duo"},
                {"CI_TEST_DESTINATION_RUNTIME": "iOS 27.2"},
                {"CI_TEST_DESTINATION_UDID": None},
                {"CI_TEST_DESTINATION_UDID": "arbitrary"},
                {"HOMESTEAD_MARKETING_APPEARANCE": "light"},
                {"HOMESTEAD_MARKETING_APPEARANCE": "both"},
                {"HOMESTEAD_MARKETING_APPEARANCE": "dark" if appearance is None else None},
                {"HOMESTEAD_MARKETING_APPEARANCE": ""},
            ):
                with self.subTest(workflow=workflow, overrides=overrides):
                    result = self.run_hook(workflow, profile, device, appearance, **overrides)
                    self.assertEqual(result.returncode, 65, result.stderr)
                    self.assertEqual(result.stdout, b"")

    def test_ignores_ineligible_workflows_even_if_capture_flag_is_set(self):
        workflow, profile, device, appearance, _ = self.MATRIX[0]
        for name, overrides in (
            (workflow, {"CI_XCODEBUILD_ACTION": "archive", "CI_BRANCH": "main"}),
            (workflow, {"CI_XCODEBUILD_ACTION": "build-for-testing", "CI": None}),
            ("TestFlight", {}),
            ("Homestead Marketing Capture (Private)", {}),
            (workflow + " Copy", {}),
            (workflow, {"HOMESTEAD_MARKETING_CAPTURE": "0"}),
            (workflow, {"HOMESTEAD_MARKETING_CAPTURE": None}),
        ):
            with self.subTest(name=name, overrides=overrides):
                result = self.run_hook(name, profile, device, appearance, **overrides)
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stdout, b"")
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
