"""Select hosted PR checks from a NUL-delimited list of changed paths."""
import argparse
import os
import subprocess

SUITES = {
    "connection": (
        "HAClientHardeningTests", "HAWebSocketOptimizationTests",
        "MultiServerConnectionTests", "ConnectionPresentationTests",
    ),
    "dashboard": ("DashboardConfigurationXCTests", "DashboardChartRecoveryTests"),
    "camera": (
        "CameraAudioPlaybackTests", "CameraConnectionRecoveryTests",
        "CameraHLSPreparationTests", "CameraICEDiagnosticsTests",
        "CameraPlaybackRaceTests", "CameraPlaybackTests",
        "CameraWebRTCCandidateQueueTests", "CameraWebRTCConfigurationTests",
        "CameraWebRTCTests",
    ),
    "notifications": ("NativeNotificationRegistrationTests",),
    "purchases": ("HomesteadPlusTests",),
    "widgets": (
        "WidgetInfrastructureContractTests", "WidgetSnapshotPersistenceTests",
        "WidgetSensorBoardTests", "HomesteadWidgetDeepLinkTests",
    ),
}

SETTINGS = (
    "HomesteadUITests/HomesteadUITests/testSettingsNotificationsRow",
    "HomesteadUITests/HomesteadUITests/testAppearanceThemePicker",
)


def select_checks(paths, *, full_plan=False, full_ios=False):
    groups = set(SUITES) if full_plan else set()
    settings = full_plan or full_ios
    worker = full_plan
    all_unit_tests = full_ios

    for path in paths:
        if path.startswith("api/"):
            worker = True
        elif path in {
            ".github/workflows/ios.yml",
            "Scripts/ci_verification_plan.py",
            "Scripts/test_ci_verification_plan.py",
            "Scripts/verify_xcresult_tests.py",
            "Scripts/test_verify_xcresult_tests.py",
        }:
            # Exercise the full simulator selection on PRs changing CI itself.
            all_unit_tests = True
            settings = worker = True
        elif path.startswith(("Homestead.xcodeproj/", "Vendor/", "Homestead/App/")):
            groups.update(SUITES)
            settings = True
        elif path.startswith("HomesteadUITests/"):
            settings = True
        elif path.startswith("HomesteadTests/"):
            test_name = path.removeprefix("HomesteadTests/").removesuffix(".swift")
            matching = {group for group, suites in SUITES.items() if test_name in suites}
            if matching:
                groups.update(matching)
            else:
                # The test may be new or a helper shared by multiple suites.
                all_unit_tests = True
        elif path.startswith((
            "Homestead/Features/EntityDetails/Camera",
            "Homestead/Core/Utilities/Camera",
            "Homestead/Core/Models/Camera",
        )):
            groups.add("camera")
        elif path.startswith("Homestead/Features/Dashboard/Cards/Camera"):
            groups.update(("camera", "dashboard", "widgets"))
        elif path.startswith((
            "Homestead/Core/Notifications/", "Shared/Notifications/",
            "HomesteadNotificationContent/", "Homestead/Core/HomeAssistant/HAMobileAppPushNotification",
            "Homestead/Features/Settings/NativeNotificationSettingsView.swift",
        )):
            groups.add("notifications")
            if path.startswith("Homestead/Core/HomeAssistant/"):
                groups.add("connection")
            settings = True
        elif path.startswith((
            "Homestead/Core/HomeAssistant/HACamera",
            "Homestead/Core/HomeAssistant/HAMobileAppCamera",
        )):
            groups.update(("camera", "connection"))
        elif path.startswith(("Homestead/Core/HomeAssistant/", "Homestead/Core/Networking/")) or path.startswith(
            ("Homestead/Core/State/HA", "Homestead/Features/Connection/")
        ):
            groups.add("connection")
        elif path.startswith((
            "Homestead/Core/Dashboard/", "Homestead/Core/State/Dashboard",
            "Homestead/Core/State/HomesteadICloudSync", "Homestead/Features/Dashboard/",
        )):
            groups.update(("dashboard", "widgets"))
        elif path == "Homestead/Resources/Homestead.storekit":
            groups.update(("purchases", "widgets"))
        elif path.startswith(("Shared/Commerce/", "Homestead/Core/Commerce/")):
            groups.update(("purchases", "widgets"))
        elif path.startswith((
            "Homestead/Core/Widgets/", "HomesteadWidgets/", "Shared/Widgets/",
            "Shared/WidgetInfrastructure/",
        )):
            groups.add("widgets")
        elif path.startswith((
            "Homestead/Features/Settings/", "Homestead/Core/State/HomesteadAppearance",
            "Homestead/Core/State/HomesteadTab", "Homestead/Core/Permissions/", "AppIcon.icon/",
        )):
            settings = True
            if path == "Homestead/Features/Settings/HomesteadPlusView.swift":
                groups.add("purchases")
        elif path.startswith(("Homestead/", "Shared/")):
            # New or shared paths still compile and run the focused regression suites.
            groups.update(SUITES)

    selectors = ["HomesteadTests"] if all_unit_tests else [
        f"HomesteadTests/{suite}"
        for group, suites in SUITES.items() if group in groups
        for suite in suites
    ]
    if settings:
        selectors.extend(SETTINGS)
    return selectors, settings, worker


def changed_paths(base):
    # Actions checks out the PR merge commit; its base parent is the comparison
    # point. Include both rename paths so moving a file cannot hide its old scope.
    return [
        os.fsdecode(path)
        for path in subprocess.check_output(
            ["git", "diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--"]
        ).split(b"\0") if path
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", nargs="?", help="Base commit for a focused PR plan")
    parser.add_argument("--full-ios", action="store_true", help="Run the full unit target and Settings smoke tests")
    args = parser.parse_args()
    selectors, settings, worker = select_checks(
        changed_paths(args.base) if args.base else (),
        full_plan=not args.base and not args.full_ios,
        full_ios=args.full_ios,
    )
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"ios={str(bool(selectors)).lower()}", file=output)
        print(f"selectors={' '.join(selectors)}", file=output)
        print(f"settings={str(settings).lower()}", file=output)
        print(f"worker={str(worker).lower()}", file=output)


if __name__ == "__main__":
    main()
