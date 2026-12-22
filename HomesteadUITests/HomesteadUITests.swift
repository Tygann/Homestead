//
//  HomesteadUITests.swift
//  HomesteadUITests
//
//  Created by Tyler Keegan on 5/20/26.
//

import XCTest

final class HomesteadUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testSettingsNotificationsRow() {
        let app = XCUIApplication()
        for appearance in ["light", "dark"] {
            app.launchArguments = ["--preview-screen", "settings", "--preview-appearance", appearance]
            app.launch()

            let root = app.staticTexts["Root Settings"]
            XCTAssertTrue(root.waitForExistence(timeout: 10))
            root.tap()

            let notifications = app.staticTexts["Notifications"]
            for _ in 0..<5 {
                if notifications.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(notifications.isHittable)

            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Homestead Settings - \(appearance)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }

    @MainActor
    func testDashboardToolbarSettingsFallback() {
        let app = XCUIApplication()
        for appearance in ["light", "dark"] {
            app.launchArguments = [
                "--preview-screen", "home",
                "--preview-card-state", "resize",
                "--preview-appearance", appearance
            ]
            app.launch()

            let settings = app.buttons["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15), "The native toolbar button is missing")
            XCTAssertTrue(settings.isHittable, "The fallback must remain tappable")
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Homestead toolbar avatar - \(appearance)"
            screenshot.lifetime = .keepAlways
            add(screenshot)

            settings.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testAppearanceThemePicker() {
        let app = XCUIApplication()
        for appearance in ["light", "dark"] {
            app.launchArguments = ["--preview-screen", "appearance", "--preview-appearance", appearance]
            app.launch()

            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Theme"].exists || app.buttons["Theme"].exists)

            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Homestead Theme picker - \(appearance)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }

    @MainActor
    func testDashboardLayoutCapture() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--preview-screen", "home",
            "--preview-card-state", "resize",
            "--preview-appearance", "light"
        ]
        app.launch()
        let security = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Security")).firstMatch
        XCTAssertTrue(security.waitForExistence(timeout: 15), "The fictional dashboard did not render")
        let dashboard = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        dashboard.name = "Dashboard with summary chips and tiles (initial simulator pose)"
        dashboard.lifetime = .keepAlways
        add(dashboard)
    }
}
