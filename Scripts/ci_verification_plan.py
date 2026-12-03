"""Select hosted PR checks from a NUL-delimited list of changed paths."""
import os
import subprocess
import sys

SUITES = {
    "connection": (
        "HAClientHardeningTests", "HAWebSocketOptimizationTests",
        "MultiServerConnectionTests", "ConnectionPresentationTests",
    ),
    "dashboard": ("DashboardConfigurationXCTests", "DashboardChartRecoveryTests"),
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


def select_checks(paths, *, full_plan=False):
    groups = set(SUITES) if full_plan else set()
    settings = worker = bool(full_plan)
    all_unit_tests = False

    for path in paths:
        if path.startswith("api/"):
            worker = True
        elif path in {
            ".github/workflows/ios.yml",
            "Scripts/ci_verification_plan.py",
            "Scripts/test_ci_verification_plan.py",
        }:
            groups.update(SUITES)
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
            "Homestead/Core/State/HomesteadTab", "Homestead/Core/Notifications/",
            "Homestead/Core/Permissions/", "HomesteadNotificationContent/", "AppIcon.icon/",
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
    base = sys.argv[1] if len(sys.argv) > 1 else ""
    selectors, settings, worker = select_checks(
        changed_paths(base) if base else (), full_plan=not base
    )
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"selectors={' '.join(selectors)}", file=output)
        print(f"settings={str(settings).lower()}", file=output)
        print(f"worker={str(worker).lower()}", file=output)


if __name__ == "__main__":
    main()
