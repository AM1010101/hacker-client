import XCTest
import UIKit

final class NativeAppAccessibilityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-native.didTour", "YES"]
    }

    @MainActor
    func testWelcomeTourNavigation() {
        app.launchArguments = ["-native.didTour", "NO"]
        app.launch()
        let next = app.buttons["Continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        next.tap()
        app.buttons["Back"].tap()
        for title in ["Read without a signal", "Keep your favourites", "Ask on your device"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 3))
            next.tap()
        }
        XCTAssertTrue(app.staticTexts["Join the conversation"].waitForExistence(timeout: 3))
        app.buttons["Start reading"].tap()
        XCTAssertTrue(app.buttons["tab-feeds"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testWelcomeCanBeSkipped() {
        app.launchArguments = ["-native.didTour", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 8))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["tab-feeds"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPrimaryTabsPassAccessibilityAudit() throws {
        app.launch()
        XCTAssertTrue(app.buttons["tab-feeds"].waitForExistence(timeout: 10))

        var failures: [String] = []
        auditCurrentScreen(named: "Feeds", failures: &failures)
        for (identifier, title) in [("tab-search", "Search"), ("tab-saved", "Saved"), ("tab-offline", "Offline"), ("tab-settings", "Settings")] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing \(title) tab")
            button.tap()
            auditCurrentScreen(named: title, failures: &failures)
        }
        app.buttons["tab-feeds"].tap()
        app.buttons["tab-feeds"].tap()
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    @MainActor
    func testTabletLandscapeNavigation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        app.launch()
        device.orientation = .landscapeLeft
        let landscape = NSPredicate { object, _ in
            guard let window = object as? XCUIApplication else { return false }
            return window.frame.width > window.frame.height
        }
        let rotated = XCTNSPredicateExpectation(predicate: landscape, object: app)
        wait(for: [rotated], timeout: 10)
        for id in ["tab-saved", "tab-search", "tab-feeds"] {
            let tab = app.buttons[id]
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            XCTAssertTrue(tab.isHittable)
            tab.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == YES"), object: tab)
            wait(for: [selected], timeout: 5)
        }
    }

    @MainActor
    private func auditCurrentScreen(named screen: String, failures: inout [String]) {
        if #available(iOS 17.0, *) {
            var issues: [String] = []
            do {
                try app.performAccessibilityAudit { issue in
                    let element = issue.element
                    let description = element.map { "\(issue.detailedDescription) [\($0.label), \($0.identifier), \($0.frame)]" } ?? issue.detailedDescription
                    issues.append(description)
                    print("Accessibility audit issue on \(screen): \(description)")
                    return true
                }
                if !issues.isEmpty {
                    failures.append("\(screen): \(issues.joined(separator: "; "))")
                    attachScreenshot(for: screen)
                }
            } catch {
                failures.append("\(screen): \((issues + [error.localizedDescription]).joined(separator: "; "))")
                attachScreenshot(for: screen)
            }
        }
    }

    private func attachScreenshot(for screen: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Accessibility audit failure — \(screen)"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Capture \(screen) accessibility audit failure") { activity in
            activity.add(attachment)
        }
    }
}

final class NativeAppLaunchPerformanceUITests: XCTestCase {
    @MainActor
    func testApplicationLaunchDuration() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-native.didTour", "YES"]
        let options = XCTMeasureOptions()
        options.iterationCount = 3

        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
            XCTAssertTrue(app.buttons["tab-feeds"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }
}
