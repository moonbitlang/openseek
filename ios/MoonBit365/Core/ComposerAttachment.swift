import Foundation
import UniformTypeIdentifiers

struct ComposerAttachmentPolicy: Decodable, Equatable {
    static let preferredImages: [UTType] = [.png, .jpeg, .webP, .gif]
    let accept: String
    let maxBytes: Int

    var acceptsAny: Bool { accept.isEmpty || accept == "*/*" }
    var types: [UTType] {
        if acceptsAny { return [.item] }
        return accept.split(separator: ",").compactMap { value in
            if value.first == "." { return UTType(filenameExtension: String(value.dropFirst())) }
            return UTType(mimeType: String(value))
        }
    }
    var allowsImages: Bool { acceptsAny || types.contains { $0.conforms(to: .image) } }
    func acceptsPhotoDirectly(_ type: UTType) -> Bool {
        acceptsAny ? Self.preferredImages.contains(type) : types.contains(type)
    }
}

struct ComposerAttachment {
    let name, type, base64: String
    static func encode(_ data: Data, name: String, type: String, limit: Int) throws -> Self {
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return Self(name: name, type: type, base64: data.base64EncodedString())
    }

    var payload: [String: String] { ["name": name, "type": type, "base64": base64] }
}
