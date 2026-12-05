import unittest

from ci_verification_plan import SETTINGS, SUITES, select_checks


class VerificationPlanTests(unittest.TestCase):
    def test_docs_do_not_start_further_checks(self):
        self.assertEqual(select_checks(["Docs/DEVELOPMENT_WORKFLOW.md"]), ([], False, False))

    def test_api_only(self):
        self.assertEqual(select_checks(["api/src/index.test.ts"]), ([], False, True))

    def test_connection_without_settings(self):
        selected, settings, worker = select_checks(["Homestead/Core/HomeAssistant/HAConnectionRecoveryPolicy.swift"])
        self.assertEqual(selected, [f"HomesteadTests/{suite}" for suite in SUITES["connection"]])
        self.assertFalse(settings or worker)

    def test_dashboard_and_widgets_without_settings(self):
        selected, settings, _ = select_checks(["Homestead/Core/State/DashboardConfigurationMigration.swift"])
        self.assertIn("HomesteadTests/DashboardConfigurationXCTests", selected)
        self.assertIn("HomesteadTests/WidgetSnapshotPersistenceTests", selected)
        self.assertFalse(settings)

    def test_storekit_and_widget_contract(self):
        selected, settings, _ = select_checks(["Homestead/Resources/Homestead.storekit"])
        self.assertIn("HomesteadTests/HomesteadPlusTests", selected)
        self.assertIn("HomesteadTests/WidgetInfrastructureContractTests", selected)
        self.assertFalse(settings)

    def test_shared_fallback(self):
        selected, settings, _ = select_checks(["Shared/FutureModule/Factory.swift"])
        self.assertEqual(len(selected), sum(map(len, SUITES.values())))
        self.assertFalse(settings)

    def test_settings_and_ui_test_only(self):
        for path in (
            "Homestead/Core/State/HomesteadAppearanceSettings.swift",
            "HomesteadUITests/HomesteadUITests.swift",
        ):
            with self.subTest(path=path):
                self.assertEqual(select_checks([path]), (list(SETTINGS), True, False))

    def test_camera_routing_preserves_related_checks(self):
        for path, groups in (
            ("Homestead/Features/EntityDetails/CameraPlaybackRace.swift", ("camera",)),
            ("Homestead/Features/Dashboard/Cards/CameraCardPreview.swift", ("camera", "dashboard", "widgets")),
            ("Homestead/Core/HomeAssistant/HAMobileAppCameraStream.swift", ("camera", "connection")),
        ):
            with self.subTest(path=path):
                selected, settings, worker = select_checks([path])
                self.assertFalse(settings or worker)
                self.assertEqual(set(selected), {
                    f"HomesteadTests/{suite}" for group in groups for suite in SUITES[group]
                })

    def test_notification_sources_select_registration_and_settings_smoke(self):
        for path in (
            "Homestead/Core/Notifications/HomesteadPushRegistration.swift",
            "Shared/Notifications/NotificationPayload.swift",
            "HomesteadNotificationContent/NotificationViewController.swift",
            "Homestead/Features/Settings/NativeNotificationSettingsView.swift",
        ):
            with self.subTest(path=path):
                self.assertEqual(select_checks([path]), (
                    ["HomesteadTests/NativeNotificationRegistrationTests", *SETTINGS], True, False
                ))

    def test_home_assistant_push_contract_keeps_connection_checks(self):
        selected, settings, worker = select_checks([
            "Homestead/Core/HomeAssistant/HAMobileAppPushNotification.swift"
        ])
        self.assertEqual(selected, [
            *(f"HomesteadTests/{suite}" for suite in SUITES["connection"]),
            "HomesteadTests/NativeNotificationRegistrationTests",
            *SETTINGS,
        ])
        self.assertTrue(settings)
        self.assertFalse(worker)

    def test_known_and_unknown_unit_test_only_changes(self):
        selected, settings, worker = select_checks(["HomesteadTests/WidgetSnapshotPersistenceTests.swift"])
        self.assertEqual(selected, [f"HomesteadTests/{suite}" for suite in SUITES["widgets"]])
        self.assertFalse(settings or worker)
        self.assertEqual(select_checks(["HomesteadTests/NewTests.swift"]), (["HomesteadTests"], False, False))

    def test_mixed_changes_union_checks_without_duplicates(self):
        selected, settings, worker = select_checks([
            "api/package-lock.json",
            "Homestead/Features/Settings/HomesteadPlusView.swift",
            "HomesteadTests/HomesteadPlusTests.swift",
        ])
        self.assertEqual(selected, ["HomesteadTests/HomesteadPlusTests", *SETTINGS])
        self.assertTrue(settings and worker)

    def test_workflow_changes_exercise_the_full_ios_plan_and_worker(self):
        for path in (
            ".github/workflows/ios.yml",
            "Scripts/ci_verification_plan.py",
            "Scripts/test_ci_verification_plan.py",
            "Scripts/verify_xcresult_tests.py",
            "Scripts/test_verify_xcresult_tests.py",
        ):
            with self.subTest(path=path):
                self.assertEqual(select_checks([path]), (["HomesteadTests", *SETTINGS], True, True))

    def test_weekly_run_selects_the_whole_unit_target_and_settings_only(self):
        self.assertEqual(select_checks([], full_ios=True), (["HomesteadTests", *SETTINGS], True, False))

    def test_manual_dispatch_preserves_the_focused_plan_and_worker(self):
        selected, settings, worker = select_checks([], full_plan=True)
        self.assertEqual(len(selected), sum(map(len, SUITES.values())) + len(SETTINGS))
        self.assertTrue(settings and worker)


if __name__ == "__main__":
    unittest.main()
