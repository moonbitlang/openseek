import XCTest
@testable import MoonBit365

final class LocationModelTests: XCTestCase {
    func testPlaceFormattingDeduplicatesMunicipalityAndCombinesChineseAddress() {
        let place = ConsoleLocationPlace.from(
            country: "中国",
            province: "上海市",
            city: "上海市",
            district: "黄浦区",
            street: "西藏中路",
            neighborhood: "来福士广场"
        )
        XCTAssertEqual(place?.formattedAddress, "上海市黄浦区西藏中路来福士广场")

        let englishPlace = ConsoleLocationPlace.from(
            country: "China",
            province: "Shanghai",
            city: "Shanghai",
            district: "Huangpu",
            street: "East Nanjing Rd",
            neighborhood: nil
        )
        XCTAssertEqual(englishPlace?.formattedAddress, "Shanghai, Huangpu, East Nanjing Rd")
    }

    func testAccuracyParsingDefaultsToPreciseAndAcceptsApproximate() {
        XCTAssertEqual(ConsoleLocationAccuracy.parse(from: "{}"), .precise)
        XCTAssertEqual(ConsoleLocationAccuracy.parse(from: "{\"desired_accuracy\":\"approximate\"}"), .approximate)
        XCTAssertEqual(ConsoleLocationAccuracy.parse(from: "{\"desired_accuracy\":\"precise\"}"), .precise)
        XCTAssertEqual(ConsoleLocationAccuracy.parse(from: "{\"desired_accuracy\":\"invalid\"}"), .precise)
    }
}
