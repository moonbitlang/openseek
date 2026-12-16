import UniformTypeIdentifiers
import XCTest
@testable import MoonBit365

final class ComposerAttachmentTests: XCTestCase {
    func testAttachmentPolicyAcceptsExtensionsAndMIMETypes() {
        let documents = ComposerAttachmentPolicy(accept: ".pdf,text/plain", maxBytes: 100)
        XCTAssertTrue(documents.types.contains(.pdf))
        XCTAssertTrue(documents.types.contains(.plainText))
        XCTAssertFalse(documents.allowsImages)
        XCTAssertTrue(ComposerAttachmentPolicy(accept: ".pdf,image/png", maxBytes: 100).allowsImages)
    }

    func testUnrestrictedFilesStillRequirePhotoConversionForHEIC() {
        for accept in ["", "*/*"] {
            let policy = ComposerAttachmentPolicy(accept: accept, maxBytes: 100)
            XCTAssertEqual(policy.types, [.item])
            XCTAssertTrue(policy.allowsImages)
            XCTAssertTrue(policy.acceptsPhotoDirectly(.jpeg))
            XCTAssertFalse(policy.acceptsPhotoDirectly(.heic))
        }
    }

    func testAttachmentLimitAppliesToRawBytesBeforeBase64() throws {
        let data = Data("Hi".utf8)
        let file = try ComposerAttachment.encode(data, name: "note.txt", type: "text/plain", limit: data.count)
        XCTAssertEqual(file.payload, ["name": "note.txt", "type": "text/plain", "base64": "SGk="])
        XCTAssertThrowsError(try ComposerAttachment.encode(data, name: "note.txt", type: "text/plain", limit: data.count - 1)) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadTooLarge)
        }
    }
}
