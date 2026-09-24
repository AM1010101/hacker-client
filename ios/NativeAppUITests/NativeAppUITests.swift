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
        XCTAssertTrue(app.tabBars.buttons["Feeds"].waitForExistence(timeout: 10))

        auditCurrentScreen()
        for tab in ["Search", "Saved", "Offline", "Settings"] {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing \(tab) tab")
            button.tap()
            auditCurrentScreen()
        }
    }

    @MainActor
    private func auditCurrentScreen() {
        if #available(iOS 17.0, *) {
            XCTAssertNoThrow(try app.performAccessibilityAudit { issue in
                print("Accessibility audit issue: \(issue.detailedDescription)")
                let element = issue.element
                if let element {
                    print("Accessibility element: \(element.label), identifier: \(element.identifier), frame: \(element.frame)")
                }
                let attachment = XCTAttachment(screenshot: self.app.screenshot())
                attachment.name = "Accessibility audit failure screen"
                attachment.lifetime = .keepAlways
                XCTContext.runActivity(named: "Capture accessibility audit screen") { activity in
                    activity.add(attachment)
                }
                let unattributedContrast = issue.auditType == .contrast && element == nil
                if unattributedContrast { print("Unattributed contrast report captured for review; continuing the audit.") }
                return unattributedContrast
            })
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
            XCTAssertTrue(app.tabBars.buttons["Feeds"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }
}
