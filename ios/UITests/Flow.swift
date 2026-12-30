import XCTest

final class Flow: XCTestCase {
  @MainActor func testLargeText() throws {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.navigationBars["Export"].waitForExistence(timeout: 8))
    let normalHeight = app.buttons["Export file"].frame.height
    try app.performAccessibilityAudit(for: [.textClipped])
    app.terminate()
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    app.launch()
    XCTAssertTrue(app.navigationBars["Export"].waitForExistence(timeout: 8))
    capture("Large type")
    try app.performAccessibilityAudit(for: [.dynamicType, .textClipped])
    let action = app.buttons["Export file"]
    for _ in 0..<5 where !action.isHittable { app.swipeUp() }
    XCTAssertTrue(action.isHittable)
    XCTAssertGreaterThan(action.frame.height, normalHeight)
    capture("Large type action")
    try app.performAccessibilityAudit(for: [.textClipped])
  }

  @MainActor func testReview() {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.navigationBars["Export"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["sample"].exists)
    let gps = app.switches["Include GPS routes"].firstMatch
    XCTAssertEqual(gps.value as? String, "0")
    XCTAssertTrue(app.buttons["Export file"].isEnabled)
    capture("Start")
    app.buttons["dates"].tap()
    app.buttons["Last 5 days"].tap()
    XCTAssertTrue(app.buttons["Export file"].isEnabled)
    let categories = app.buttons["categories"].firstMatch
    categories.tap()
    XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
    app.buttons["Presets"].tap()
    let preset = app.buttons["Training and nutrition"]
    XCTAssertTrue(preset.waitForExistence(timeout: 4))
    preset.tap()
    XCTAssertTrue(categories.label.contains("Training and nutrition"))
    app.buttons["Clear selection"].tap()
    XCTAssertTrue(app.buttons["Select all"].exists)
    XCTAssertFalse(app.buttons["Export file"].isEnabled)
    XCTAssertTrue(app.buttons["Export file"].isHittable)
    app.buttons["Select all"].tap()
    capture("Categories")
    categories.tap()
    app.buttons["format"].tap()
    app.buttons["CSV"].tap()
    let protection = app.switches["Require password"].firstMatch
    protection.switches.firstMatch.tap()
    XCTAssertFalse(app.buttons["Export encrypted file"].isEnabled)
    if !app.buttons["nutrition"].isHittable { app.swipeUp() }
    app.buttons["nutrition"].tap()
    XCTAssertTrue(app.navigationBars["Nutrition"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.switches["Require password"].firstMatch.value as? String, "1")
    XCTAssertFalse(app.buttons["Export encrypted file"].isEnabled)
    XCTAssertTrue(
      app.buttons["format"].firstMatch.value as? String == "CSV"
        || app.buttons["format"].firstMatch.label.contains("CSV"))
    XCTAssertFalse(app.switches["Include GPS routes"].exists)
    capture("Nutrition")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.navigationBars.buttons["About"].tap()
    XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["SendMyHealth"].exists)
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "I believe you should always have free access")
      ).firstMatch.exists)
    app.buttons["Privacy policy"].tap()
    XCTAssertTrue(app.staticTexts["What the app reads"].waitForExistence(timeout: 5))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.tabBars.buttons["Destinations"].tap()
    capture("Destinations")
    for name in ["S3-compatible", "WebDAV"] {
      app.buttons["Set up manually"].tap()
      app.buttons[name].tap()
      XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
      XCTAssertTrue(app.secureTextFields["ZIP passphrase"].exists)
      app.buttons["Cancel"].tap()
    }
    app.buttons["Set up manually"].tap()
    app.buttons["Add server"].tap()
    XCTAssertTrue(app.navigationBars["Add server"].waitForExistence(timeout: 5))
    capture("Server")
    guard UIDevice.current.name == "SendMyHealth-ProgressTests" else { return }
    let address = app.textFields.firstMatch
    address.tap()
    address.typeText("https://example.invalid/v1/apple-health")
    app.buttons["Save"].tap()
    let row = app.buttons["server-settings"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    app.tabBars.buttons["Export"].tap()
    if app.navigationBars["About"].exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
    let send = app.buttons["Send to example.invalid"]
    if !send.isHittable { app.swipeUp() }
    send.tap()
    XCTAssertTrue(app.buttons["Send once"].waitForExistence(timeout: 4))
    let scope = app.alerts.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Last 5 days", "GPS excluded"))
    XCTAssertTrue(scope.firstMatch.exists)
    capture("Confirm send")
    app.buttons["Cancel"].tap()
    app.tabBars.buttons["Destinations"].tap()
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.78)).tap()
    XCTAssertTrue(app.navigationBars["Edit server"].waitForExistence(timeout: 5))
    app.buttons["Delete destination"].tap()
    app.sheets.buttons["Delete destination"].tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
  }
  @MainActor func capture(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.lifetime = .keepAlways
    shot.name = name
    add(shot)
  }
}
