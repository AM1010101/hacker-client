import XCTest

final class NativeAppAccessibilityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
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
        let options = XCTMeasureOptions()
        options.iterationCount = 3

        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
            XCTAssertTrue(app.buttons["tab-feeds"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }
}
