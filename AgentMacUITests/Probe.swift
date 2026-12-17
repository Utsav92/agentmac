import XCTest

/// Smoke tests for the real UI. They take over the pointer while running:
///   xcodebuild -project AgentMac.xcodeproj -scheme AgentMacUI test
final class AgentMacUITests: XCTestCase {
    var app: XCUIApplication!

    @MainActor private func launch(onboarded: Bool) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["AGENTMAC_DATA_DIR"] = NSTemporaryDirectory() + "agentmac-uitests-\(UUID().uuidString)"
        app.launchArguments = ["-general.onboarded", onboarded ? "YES" : "NO", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
    }
    @MainActor private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor func testOnboarding() {
        launch(onboarded: false)
        XCTAssertTrue(element("onboarding.start").waitForExistence(timeout: 10))
    }
    @MainActor func testComposerAndVoiceControlsExist() {
        launch(onboarded: true)
        for id in ["composer.input", "composer.attach", "composer.voice", "composer.send"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 10), id)
        }
    }
    @MainActor func testSidebarNavigation() {
        launch(onboarded: true)
        for id in ["organizer", "workflows", "models", "settings"] {
            let row = element("sidebar.\(id)")
            XCTAssertTrue(row.waitForExistence(timeout: 10), id)
            row.click()
        }
    }
    @MainActor func testKeyboardNewConversation() {
        launch(onboarded: true)
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(element("composer.input").waitForExistence(timeout: 10))
    }
}
