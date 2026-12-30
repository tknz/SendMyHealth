import XCTest

extension Flow {
  @MainActor func testScan() throws {
    try XCTSkipUnless(
      ["SendMyHealth-PairTests", "SendMyHealth-ProgressTests"].contains(UIDevice.current.name))
    let app = XCUIApplication()
    app.launch()
    app.tabBars.buttons["Destinations"].tap()
    app.buttons["Scan QR code"].tap()
    app.buttons["Choose QR image"].tap()
    let first = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 8))
    first.tap()
    let button = app.buttons["Confirm address"]
    guard button.waitForExistence(timeout: 6) else {
      capture("Failure")
      XCTFail("No warning")
      return
    }
    capture("Warning")
    XCTAssertTrue(app.staticTexts["https://example.org/v1/apple-health"].exists)
    button.tap()
    XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.debugDescription.contains("sample-only"))
    XCTAssertFalse(app.debugDescription.contains("X-User-Id"))
    capture("Confirm")
    app.buttons["Set up sync"].tap()
    let nutrition = app.switches["Nutrition"]
    if !nutrition.isHittable { app.swipeUp() }
    XCTAssertEqual(nutrition.value as? String, "0")
    nutrition.switches.firstMatch.tap()
    XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 4))
    app.buttons["Review"].tap()
    XCTAssertTrue(app.buttons["Enable and start sync"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Save for manual sync"].exists)
    capture("ReviewSync")
    app.buttons.matching(identifier: "Cancel").allElementsBoundByIndex.last?.tap()
    app.navigationBars.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Scan QR code"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.staticTexts["example.org"].exists)
  }
}
