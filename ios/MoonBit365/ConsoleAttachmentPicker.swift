import PhotosUI
import UIKit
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

enum ComposerPickedFile {
    case document(URL), photo(NSItemProvider), camera(UIImage)
    case paste(Data, name: String, type: UTType)

    // A Photos file representation exists only for the provider callback.
    // Read one representation at a time and preserve the batch's selection order.
    func payload(for policy: ComposerAttachmentPolicy) async throws -> ComposerAttachment {
        switch self {
        case .paste(let data, let name, let type):
            let file = name as NSString
            let filename: String
            if let ext = type.preferredFilenameExtension, UTType(filenameExtension: file.pathExtension) != type {
                filename = file.deletingPathExtension + "." + ext
            } else {
                filename = name
            }
            return try ComposerAttachment.encode(data, name: filename, type: type.preferredMIMEType ?? "", limit: policy.maxBytes)
        case .document(let url):
            return try Self.read(url, policy: policy)
        case .camera(let image):
            return try Self.jpeg(image, name: "Photo", limit: policy.maxBytes)
        case .photo(let provider):
            let name = provider.suggestedName
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
                    do {
                        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                        let type = Self.type(of: url)
                        if policy.acceptsPhotoDirectly(type) {
                            continuation.resume(returning: try Self.read(url, policy: policy, suggestedName: name))
                        } else {
                            // A library can vend HEIC even when a compatible representation was requested.
                            guard let image = UIImage(contentsOfFile: url.path) else { throw CocoaError(.fileReadCorruptFile) }
                            continuation.resume(returning: try Self.jpeg(image, name: name ?? url.lastPathComponent, limit: policy.maxBytes))
                        }
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
    }

    private static func type(of url: URL) -> UTType {
        UTType(filenameExtension: url.pathExtension) ?? (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? .data
    }

    private static func read(_ url: URL, policy: ComposerAttachmentPolicy, suggestedName: String? = nil) throws -> ComposerAttachment {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > policy.maxBytes {
            throw CocoaError(.fileReadTooLarge)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let type = type(of: url)
        let filename = suggestedName.map { URL(fileURLWithPath: $0).deletingPathExtension().appendingPathExtension(url.pathExtension).lastPathComponent }
        return try ComposerAttachment.encode(data, name: filename ?? url.lastPathComponent, type: type.preferredMIMEType ?? "", limit: policy.maxBytes)
    }

    private static func jpeg(_ image: UIImage, name: String, limit: Int) throws -> ComposerAttachment {
        guard let data = image.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileReadCorruptFile) }
        return try ComposerAttachment.encode(data, name: (name as NSString).deletingPathExtension + ".jpg", type: "image/jpeg", limit: limit)
    }
}

@MainActor final class ConsoleAttachmentPicker: NSObject, PHPickerViewControllerDelegate,
    UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIAdaptivePresentationControllerDelegate {
    enum Source { case photos, camera, files }

    weak var presenter: UIViewController?
    private var selection: (([ComposerPickedFile]) -> Void)?

    func menu(choose: @escaping (Source) -> Void) -> UIMenu {
        var actions = [UIAction(title: String(localized: "Photo Library"), image: UIImage(systemName: "photo.on.rectangle")) { _ in choose(.photos) }]
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            actions.append(UIAction(title: String(localized: "Take Photo"), image: UIImage(systemName: "camera")) { _ in choose(.camera) })
        }
        actions.append(UIAction(title: String(localized: "Choose Files"), image: UIImage(systemName: "folder")) { _ in choose(.files) })
        return UIMenu(children: actions)
    }

    func present(_ source: Source, policy: ComposerAttachmentPolicy, from button: UIButton,
                 selection: @escaping ([ComposerPickedFile]) -> Void) {
        guard let presenter, presenter.presentedViewController == nil else { return }
        let picker: UIViewController
        switch source {
        case .photos:
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selection = .ordered
            config.selectionLimit = 0
            config.preferredAssetRepresentationMode = .compatible
            let photos = PHPickerViewController(configuration: config)
            photos.delegate = self
            picker = photos
        case .camera:
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
            let camera = UIImagePickerController()
            camera.sourceType = .camera
            camera.mediaTypes = [UTType.image.identifier]
            camera.delegate = self
            picker = camera
        case .files:
            let files = UIDocumentPickerViewController(forOpeningContentTypes: policy.types, asCopy: true)
            files.allowsMultipleSelection = true
            files.delegate = self
            picker = files
        }
        self.selection = selection
        picker.popoverPresentationController?.sourceView = button
        picker.popoverPresentationController?.sourceRect = button.bounds
        picker.presentationController?.delegate = self
        presenter.present(picker, animated: true)
    }

    private func finish(_ picker: UIViewController, _ files: [ComposerPickedFile]) {
        let deliver = selection
        selection = nil
        picker.dismiss(animated: true) {
            if !files.isEmpty { deliver?(files) }
        }
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        finish(picker, results.map { .photo($0.itemProvider) })
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(controller, urls.map(ComposerPickedFile.document))
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(controller, []) }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(picker, []) }
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        finish(picker, (info[.originalImage] as? UIImage).map { [.camera($0)] } ?? [])
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { selection = nil }
}
