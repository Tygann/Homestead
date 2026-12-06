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
            "--preview-appearance", "light",
            "--preview-layout-chip-overflow"
        ]
        app.launch()
        let alex = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Alex")).firstMatch
        XCTAssertTrue(alex.waitForExistence(timeout: 15), "The fictional dashboard did not render")
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        capture("Dashboard chip row before scroll")

        let rowY = (alex.frame.midY - app.frame.minY) / app.frame.height
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: rowY))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: rowY))
        let security = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Security")).firstMatch
        // Offscreen SwiftUI buttons can have an invalid activation point.
        // Drag first, then wait for the chip's real frame to enter the window.
        for _ in 0..<8 {
            from.press(forDuration: 0.05, thenDragTo: to)
            if security.exists {
                let frame = security.frame
                if frame.width > 5, frame.minX >= app.frame.minX,
                   frame.maxX < app.frame.maxX, frame.midX < app.frame.maxX - 45 { break }
            }
        }
        let trailingFrame = security.frame
        guard !trailingFrame.isEmpty, trailingFrame.minX >= app.frame.minX,
              trailingFrame.maxX < app.frame.maxX, trailingFrame.midX < app.frame.maxX - 45 else {
            XCTFail("The last chip did not scroll clear of the side controls")
            return
        }
        XCTAssertTrue(security.isHittable, "The fully visible last chip should be tappable")
        capture("Dashboard chip row at the trailing endpoint")

        security.tap()
        XCTAssertTrue(alex.waitForNonExistence(timeout: 5), "Tapping the last chip should open its summary")
        capture("Security summary opened from the trailing chip")
    }
}
