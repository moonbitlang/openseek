import XCTest

struct Snapshot<T: Decodable>: Decodable { let data: T }

extension XCTestCase {
    func shellFixture() throws -> Data {
        #if SWIFT_PACKAGE
        // SwiftPM cannot bundle resources outside the ios/ package.
        let url = URL(filePath: "../../../desktop/frontend/mobile_shell/fixtures/protocol.json",
                      relativeTo: URL(filePath: #filePath))
        #else
        let url = try XCTUnwrap(Bundle(for: type(of: self)).url(forResource: "protocol", withExtension: "json"))
        #endif
        return try Data(contentsOf: url)
    }
}
