import HealthKit
import XCTest

@testable import SendMyHealth

final class FieldTests: XCTestCase {
  func testSyncFields() {
    let fields = Group.allCases.flatMap(\.fields)
    XCTAssertEqual(Set(fields.map(\.name)).count, fields.count)
    XCTAssertEqual(Set(fields.map(\.type)).count, fields.count)
    for field in fields {
      if let type = field.type as? HKQuantityType {
        XCTAssertTrue(type.is(compatibleWith: field.unit), field.name)
      }
    }
    XCTAssertEqual(Group.resting.fields.first?.name, "basal_energy")
  }
}
