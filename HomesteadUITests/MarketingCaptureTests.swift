import XCTest

final class MarketingCaptureTests: XCTestCase {
    @MainActor
    func testCaptureFictionalListing() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["HOMESTEAD_MARKETING_CAPTURE"] == "1" else {
            throw XCTSkip("This test only runs in the dedicated marketing capture workflow.")
        }
        continueAfterFailure = false

        // Xcode Cloud selects the actual host simulator; the local launcher supplies the same profile key.
        let model = environment["CI_TEST_DESTINATION_DEVICE_TYPE"] ?? ""
        let inferredProfile = model.contains("iPad Pro 13-inch (M5)") ? "ipad-13-m5"
            : model == "iPhone 18 Pro" ? "iphone-18-pro" : ""
        let profile = environment["HOMESTEAD_MARKETING_PROFILE"] ?? inferredProfile
        let pose: UIDeviceOrientation = profile == "ipad-13-m5" ? .landscapeLeft : .portrait
        let size: (width: Int, height: Int)
        let scenes: [String]
        switch profile {
        case "iphone-18-pro":
            size = (1206, 2622)
            scenes = ["welcome", "home", "areas", "history", "customize"]
        case "ipad-13-m5":
            size = (2752, 2064)
            scenes = ["welcome", "home", "areas", "history", "customize"]
        case "duo-outer":
            size = (1398, 2034)
            scenes = ["welcome", "areas", "customize"]
        case "duo-inner":
            size = (2853, 2007)
            scenes = ["home", "history"]
        default:
            return XCTFail("An exact supported simulator capture profile is required")
        }

        let app = XCUIApplication()
        func launch(_ route: String, theme: String, options: [String] = []) throws {
            if app.state != .notRunning { app.terminate() }
            XCUIDevice.shared.orientation = pose
            app.launchArguments = [
                "--preview-screen", route,
                "--preview-appearance", theme,
                "--marketing-capture-fictional"
            ] + options
            app.launch()
            XCUIDevice.shared.orientation = pose
            if profile.hasPrefix("duo-") {
                let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
                let angle: Double = profile == "duo-inner" ? .pi : 0
                hinge.angle = angle
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                XCTAssertEqual(hinge.angle, angle, accuracy: 0.08)
            }
        }

        func target(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH[c] %@", label)
            ).firstMatch
        }

        func require(_ prefix: String) {
            XCTAssertTrue(target(prefix).waitForExistence(timeout: 15), "Missing preview: \(prefix)")
        }

        func capture(_ scene: String, appearance: String) throws {
            XCTAssertEqual(XCUIDevice.shared.orientation, pose)
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            let nonce = UUID().uuidString
            let tmp = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp")
            let request = tmp.appendingPathComponent("homestead-marketing-capture.request")
            let png = tmp.appendingPathComponent("homestead-marketing-\(nonce).png")
            defer {
                try? FileManager.default.removeItem(at: request)
                try? FileManager.default.removeItem(at: png)
            }
            let payload = "\(appearance) \(scene) \(nonce)\n"
            try Data(payload.utf8).write(to: request, options: .atomic)
            let deadline = Date().addingTimeInterval(25)
            while !FileManager.default.fileExists(atPath: png.path), Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            }
            let data = try Data(contentsOf: png)
            let header = Array(data.prefix(24))
            XCTAssertEqual(Array(header.prefix(16)), [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
            guard header.count == 24 else { return }
            func integer(_ offset: Int) -> Int {
                header[offset..<offset+4].reduce(0) { ($0 << 8) | Int($1) }
            }
            XCTAssertEqual(integer(16), size.width)
            XCTAssertEqual(integer(20), size.height)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "homestead-marketing-\(appearance)-\(scene)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let appearances = environment["HOMESTEAD_MARKETING_APPEARANCE"].map { [$0] } ?? ["dark", "light"]
        for appearance in appearances {
            XCTAssertTrue(["dark", "light"].contains(appearance))
            for scene in scenes {
                switch scene {
                case "welcome":
                    // Onboarding deliberately renders the existing dark intro regardless of app theme.
                    try launch("onboarding", theme: "dark", options: ["--preview-onboarding-step", "welcome"])
                    require("Your home at a glance")
                    XCTAssertTrue(app.buttons["Get Started"].exists)
                case "home":
                    try launch("home", theme: appearance, options: ["--preview-card-state", "app-store"])
                    for label in ["Thermostat", "Climate", "Security", "Home Alarm", "Front Door", "Office Light", "Humidity"] {
                        require(label)
                    }
                    XCTAssertTrue(app.buttons["Unlock"].exists)
                    XCTAssertFalse(app.staticTexts["Alex"].exists)
                case "areas":
                    try launch("home", theme: appearance, options: ["--preview-card-state", "app-store-areas"])
                    let button = app.buttons["Areas"].firstMatch
                    XCTAssertTrue(button.waitForExistence(timeout: 15))
                    button.tap()
                    for label in ["Upstairs", "Office", "Downstairs"] { require(label) }
                case "history":
                    try launch("home", theme: appearance, options: ["--preview-card-state", "app-store-history"])
                    let item = target("Living Room Temperature")
                    XCTAssertTrue(item.waitForExistence(timeout: 15))
                    item.tap()
                    for label in ["History", "Minimum", "Maximum"] { require(label) }
                case "customize":
                    try launch("dashboard-card-editor", theme: appearance, options: [
                        "--preview-entity", "climate.editor_thermostat",
                        "--preview-presentation", "control", "--preview-size", "square"
                    ])
                    require("Edit Card")
                    require("Thermostat")
                    XCTAssertTrue(app.buttons["Done"].exists)
                default: XCTFail("Unknown capture scene")
                }
                try capture(scene, appearance: appearance)
            }
        }
        app.terminate()
    }
}
