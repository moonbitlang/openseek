import Foundation
import UniformTypeIdentifiers

struct ComposerAttachmentPolicy: Decodable, Equatable {
    let accept: String
    let maxBytes: Int

    var types: [UTType] {
        accept.split(separator: ",").compactMap { value in
            if value.first == "." { return UTType(filenameExtension: String(value.dropFirst())) }
            return UTType(mimeType: String(value))
        }
    }
    var allowsImages: Bool { types.contains { $0.conforms(to: .image) } }
}

struct ComposerAttachment {
    let name, type, base64: String
    static func encode(_ data: Data, name: String, type: String, limit: Int) throws -> Self {
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return Self(name: name, type: type, base64: data.base64EncodedString())
    }

    var payload: [String: String] { ["name": name, "type": type, "base64": base64] }
}
