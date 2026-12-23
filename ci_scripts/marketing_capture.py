#!/usr/bin/env python3
"""Native framebuffer bridge for Homestead's explicitly opted-in test action."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import time

APP = "Homestead"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-3"
RUNNER = "com.tyler.HomesteadUITests.xctrunner"
UUID = r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}"
SCENES = ("welcome", "home", "areas", "history", "customize")
PROFILES = {
    "iphone-18-pro": ("iPhone 18 Pro", ("iPhone-18-Pro",), (1206, 2622), 1, "portrait", None, SCENES),
    "ipad-13-m5": ("iPad Pro 13-inch (M5)", ("iPad-Pro-13-inch-M5-12GB", "iPad-Pro-13-inch-M5-16GB"),
                    (2752, 2064), 1, "landscape", None, SCENES),
    "duo-outer": ("iPhone Duo", ("iPhone-Duo",), (1398, 2034), 1, "portrait", "closed",
                  ("welcome", "areas", "customize")),
    "duo-inner": ("iPhone Duo", ("iPhone-Duo",), (2853, 2007), 3, "landscape", "open", ("home", "history")),
}


def run(*args):
    return subprocess.check_output(["xcrun", *args], timeout=18, stderr=subprocess.PIPE)


def verify_device(inventory, udid, profile):
    _, allowed, *_ = PROFILES[profile]
    matches = [r for r in inventory["devices"].get(RUNTIME, []) if r.get("udid") == udid]
    allowed = {"com.apple.CoreSimulator.SimDeviceType." + n for n in allowed}
    if len(matches) != 1 or matches[0].get("deviceTypeIdentifier") not in allowed:
        raise ValueError(f"Simulator does not match {profile} on iOS 27.3")
    return matches[0]


def verify_png(data, size):
    if len(data) < 24 or data[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR":
        raise ValueError("Capture is not a PNG with a valid header")
    if struct.unpack_from(">II", data, 16) != size:
        raise ValueError(f"Capture is not the exact native raster {size}")


def parse_request(message, profile):
    match = re.fullmatch(r"(dark|light) ([a-z]+) (" + UUID + r")\n", message)
    if not match or match[2] not in PROFILES[profile][-1]:
        raise ValueError("Invalid capture request")
    return match.groups()


def bridge(udid, profile, appearance):
    verify_device(json.loads(run("simctl", "list", "devices", "--json")), udid, profile)
    _, _, size, display, _, _, scenes = PROFILES[profile]
    expected = {(a, s) for a in (("dark", "light") if appearance == "both" else (appearance,)) for s in scenes}
    seen = set()
    root = None
    deadline = time.monotonic() + 400
    while time.monotonic() < deadline:
        if root is None or not root.is_dir():
            try:
                container = Path(run("simctl", "get_app_container", udid, RUNNER, "data").decode().strip()).resolve()
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                time.sleep(.25)
                continue
            if udid.lower() not in {part.lower() for part in container.parts}:
                raise ValueError("Unexpected test runner path")
            if not (container / "tmp").is_dir():
                time.sleep(.2)
                continue
            run("simctl", "status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
                "--wifiMode", "active", "--wifiBars", "3", "--batteryState", "discharging", "--batteryLevel", "100")
            root = container / "tmp"
        request = root / "homestead-marketing-capture.request"
        if not request.is_file() or request.is_symlink():
            time.sleep(.15)
            continue
        texture, scene, nonce = parse_request(request.read_text(), profile)
        if nonce in seen:
            time.sleep(.15)
            continue
        if (texture, scene) not in expected:
            raise ValueError("Unexpected appearance, scene, or duplicate nonces")
        with tempfile.TemporaryDirectory(prefix="homestead-marketing-") as d:
            n = Path(d) / "native.png"
            run("simctl", "io", udid, "screenshot", "--type=png", f"--display={display}", "--mask=ignored", str(n))
            data = n.read_bytes()
        verify_png(data, size)
        target = root / f"homestead-marketing-{nonce}.png"
        tmp = target.with_suffix(".tmp")
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
            f.write(data)
        os.replace(tmp, target)
        seen.add(nonce)
        expected.remove((texture, scene))
        print(f"Verified native {profile} {texture}/{scene}: {size[0]}x{size[1]}", flush=True)
        if not expected:
            return
    raise TimeoutError("Capture requests did not finish before the bridge deadline")


def unique_attachment_sources(manifest, root, profile):
    pattern = re.compile(r"homestead-marketing-(dark|light)-([a-z]+)_.+[.]png")
    result = {}
    for test in manifest:
        for attachment in test.get("attachments", []):
            m = pattern.fullmatch(attachment.get("suggestedHumanReadableName", ""))
            if not m:
                continue
            if m[2] not in PROFILES[profile][-1] or (m[1], m[2]) in result:
                raise ValueError("Unexpected or duplicate capture attachment")
            src = root / attachment["exportedFileName"]
            if src.is_symlink() or src.resolve().parent != root.resolve():
                raise ValueError("Invalid attachment file location")
            result[(m[1], m[2])] = src
    return result


def export(profile, result, output, sha, appearance, origin, cloud_build_id, expected_udid=None):
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("Provide the exact 40-character tested app source commit")
    if origin == "xcode-cloud-native" and not re.fullmatch(UUID, cloud_build_id or ""):
        raise ValueError("Cloud export requires the verified Apple CI build UUID")
    model, _, size, display, orientation, posture, scenes = PROFILES[profile]
    summary = json.loads(run("xcresulttool", "get", "test-results", "summary", "--path", str(result), "--format", "json"))
    if summary.get("passedTests") != 1 or summary.get("failedTests") != 0:
        raise ValueError("Expected one successful dedicated screenshot test")
    if expected_udid is not None:
        if (origin!="xcode-cloud-native" or not re.fullmatch(UUID,expected_udid) or summary.get("result")!="Passed" or summary.get("skippedTests")!=0):
            raise ValueError("Expected exact successful Apple result")
    [dst] = summary["devicesAndConfigurations"]
    device = dst["device"]
    reported_model = device["modelName"]
    if reported_model not in {model, *({"iPhone"} if model == "iPhone Duo" else set())} or device["osVersion"] != "27.3":
        raise ValueError(f"Unexpected XCTest device: {reported_model}, {device['osVersion']}")
    if expected_udid is not None:
        if (str(device.get("deviceId","")).lower()!=expected_udid.lower() or device.get("architecture")!="arm64" or
            device.get("platform")!="iOS Simulator" or device.get("osBuildNumber")!="24C64"):
            raise ValueError("Apple result does not match nominated simulator")
    source = {"kind": origin, "verifiedTest": "MarketingCaptureTests/testCaptureFictionalListing"}
    if cloud_build_id:
        source["appleBuildId"] = cloud_build_id
    if origin == "mac-native":
        verify_device(json.loads(run("simctl", "list", "devices", "--json")), device["deviceId"], profile)
    expected = {(a, s) for a in (("dark", "light") if appearance == "both" else (appearance,)) for s in scenes}
    if output.exists() or output.is_symlink():
        raise ValueError("Do not overwrite an existing draft")
    with tempfile.TemporaryDirectory(prefix="homestead-capture-export-", dir=output.parent) as stage:
        staging = Path(stage)
        attachments = staging / "attachments"
        run("xcresulttool", "export", "attachments", "--path", str(result), "--output-path", str(attachments))
        manifest=json.loads((attachments/"manifest.json").read_text())
        if expected_udid is not None:
            rows=[row for row in manifest if row.get("testIdentifier")=="MarketingCaptureTests/testCaptureFictionalListing()"]
            if len(rows)!=1:
                raise ValueError("Missing exact dedicated XCTest case")
            used=set()
            for item in rows[0].get("attachments",[]):
                name=item.get("suggestedHumanReadableName","")
                if not name.startswith("homestead-marketing-"):
                    continue
                exported=item.get("exportedFileName","")
                if (not re.fullmatch(r"homestead-marketing-(dark|light)-[a-z]+_.+[.]png",name) or
                    not re.fullmatch(r"[A-Za-z0-9._-]+\.png",exported) or exported in used or
                    str(item.get("deviceId","")).lower()!=expected_udid.lower() or item.get("isAssociatedWithFailure") is not False):
                    raise ValueError("Invalid native device attachment")
                used.add(exported)
            manifest=rows
        indexed = unique_attachment_sources(manifest, attachments, profile)
        if set(indexed) != expected:
            raise ValueError("Result doesn't contain exactly the requested screenshot set")
        draft = staging / "draft"
        files = {}
        for (theme, scene), path in sorted(indexed.items()):
            data = path.read_bytes()
            verify_png(data, size)
            name = f"{theme}/{scene}.png"
            out = draft / name
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(data)
            files[name] = {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        out = {
            "schemaVersion": 1, "app": APP, "mode": "fictional-marketing",
            "source": source, "capturedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "build": {"baseSHA": sha, "device": model, "reportedDevice": reported_model,
                      "orientation": orientation, "posture": posture, "osVersion": device["osVersion"],
                      "osBuild": device["osBuildNumber"], "profile": profile, "display": display},
            "dimensions": list(size), "scenes": list(scenes), "files": files,
        }
        (draft/"capture.json").write_text(json.dumps(out, indent=2) + "\n")
        shutil.move(draft, output)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest="command", required=True)
    watch = commands.add_parser("bridge")
    watch.add_argument("udid")
    exp = commands.add_parser("export")
    exp.add_argument("result", type=Path)
    exp.add_argument("output", type=Path)
    exp.add_argument("--sha", required=True)
    exp.add_argument("--origin", choices=("mac-native", "xcode-cloud-native"), default="mac-native")
    exp.add_argument("--cloud-build-id")
    for c in (watch, exp):
        c.add_argument("--profile", choices=PROFILES, required=True)
        c.add_argument("--appearance", choices=("dark", "light", "both"), default="both")
    a = cli.parse_args()
    if a.command == "bridge":
        if not re.fullmatch(UUID, a.udid):
            cli.error("An exact simulator UUID is required")
        bridge(a.udid, a.profile, a.appearance)
    else:
        export(a.profile, a.result, a.output, a.sha, a.appearance, a.origin, a.cloud_build_id)


if __name__ == "__main__":
    main()
