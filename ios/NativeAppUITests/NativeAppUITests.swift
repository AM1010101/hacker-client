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
    func testLandscapeNavigationOnPhoneAndTablet() throws {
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

final class NativeAppReadingUITests: XCTestCase {
    @MainActor
    func testDarkModeSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-native.didTour", "YES"]
        app.launch()
        app.buttons["tab-settings"].tap()
        let toggle = app.switches["dark-mode"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let original = toggle.value as? String
        let expected = original == "1" ? "0" : "1"
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, expected)
        app.terminate()
        app.launch()
        app.buttons["tab-settings"].tap()
        XCTAssertEqual(toggle.value as? String, expected)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, original)
    }

    @MainActor
    func testScrollLiveDiscussion() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-native.didTour", "YES"]
        app.launch()
        let discussions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open discussion,'"))
        try XCTSkipUnless(discussions.firstMatch.waitForExistence(timeout: 20), "No live feed")
        let target = discussions.allElementsBoundByIndex.first { button in
            let count = Int(button.label.filter { $0.isNumber }) ?? 0
            return count >= 30 && button.isHittable
        }
        try XCTSkipUnless(target != nil, "No active discussion visible")
        target?.tap()
        let tabs = app.segmentedControls
        let comments = tabs.buttons["Comments"]
        let ai = tabs.buttons["AI"]
        XCTAssertTrue(comments.waitForExistence(timeout: 8))
        XCTAssertTrue(comments.isSelected)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        let bodies = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'comment-body-'"))
        XCTAssertTrue(bodies.firstMatch.waitForExistence(timeout: 25))
        // On iPad the feed sits beside the story, so swipe inside the story pane.
        func swipeStory(from start: CGFloat, to end: CGFloat) {
            let strip = tabs.firstMatch
            let below = CGVector(dx: 0, dy: 300)
            strip.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5)).withOffset(below)
                .press(forDuration: 0.05, thenDragTo: strip.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)).withOffset(below),
                       withVelocity: .fast, thenHoldForDuration: 0)
        }
        swipeStory(from: 0.85, to: 0.15)
        let aiCommentsHeader = app.staticTexts["Comments summary"].waitForExistence(timeout: 5)
            || app.staticTexts["From the comments"].exists
        XCTAssertTrue(aiCommentsHeader)
        XCTAssertTrue(ai.isSelected)
        swipeStory(from: 0.15, to: 0.85)
        XCTAssertTrue(comments.isSelected)
        let article = tabs.buttons["Article"]
        if article.exists {
            swipeStory(from: 0.15, to: 0.85)
            XCTAssertTrue(article.isSelected)
            comments.tap()
            XCTAssertTrue(comments.isSelected)
            // Switching pages must keep the loaded discussion instead of fetching it again.
            XCTAssertTrue(bodies.firstMatch.waitForExistence(timeout: 1))
        }
        let sort = app.buttons["comment-sort"]
        XCTAssertFalse(tabs.buttons["Newest"].exists)
        sort.tap()
        app.buttons["Newest"].tap()
        XCTAssertEqual(sort.value as? String, "Newest")
        sort.tap()
        app.buttons["HN order"].tap()
        XCTAssertEqual(sort.value as? String, "HN order")
        var body = bodies.allElementsBoundByIndex.first { $0.isHittable }
        for _ in 0..<4 where body == nil {
            app.swipeUp()
            body = bodies.allElementsBoundByIndex.first { $0.isHittable }
        }
        let visible = try XCTUnwrap(body)
        let id = visible.identifier.replacingOccurrences(of: "comment-body-", with: "")
        let header = app.buttons["comment-header-\(id)"]
        let selectedBody = app.textViews[visible.identifier]
        selectedBody.tap()
        XCTAssertTrue(selectedBody.waitForNonExistence(timeout: 3))
        XCTAssertEqual(header.value as? String, "Collapsed")
        header.tap()
        XCTAssertTrue(selectedBody.waitForExistence(timeout: 3))
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(comments.isSelected)
    }
}
