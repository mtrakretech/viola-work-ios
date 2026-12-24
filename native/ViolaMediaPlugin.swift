import Foundation
import UIKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import Capacitor

/// Opens the iPhone photo library directly (no "Photo Library / Take Photo / Choose Files" menu).
/// PHPicker runs outside the app, so no photo permission is needed: the app only receives what was chosen.
/// The page uses it through window.violaPickMedia() in native/bridge.js:
///   pick    -> the chosen files (id, name, type, size), kept in a temporary folder
///   read    -> one part of a file, so a large video never crosses the bridge in one piece
///   discard -> deletes the temporary files
@objc(ViolaMediaPlugin)
public class ViolaMediaPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ViolaMediaPlugin"
    public let jsName = "ViolaMedia"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "pick", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "read", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "discard", returnType: CAPPluginReturnPromise)
    ]

    private static let mostFiles = 30
    private static let mostBytesPerPart = 4 * 1024 * 1024
    private static let longestSide = 4096
    /// Formats every web page can show. Anything else (HEIC, RAW, TIFF) becomes a JPEG.
    private static let webImages: [UTType] = [.jpeg, .png, .gif, .webP]

    /// One visit to the photo library. Used on the main thread only.
    private final class Job {
        let call: CAPPluginCall
        var choosing = true
        var cancelled = false
        var loading: Progress?
        var files: [[String: Any]] = []
        var failed = 0
        init(_ call: CAPPluginCall) { self.call = call }
    }
    private var job: Job?

    private static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("viola-picked", isDirectory: true)
    }

    override public func load() {
        Self.emptyFolder()   // left behind if the app was closed while reading
    }

    // MARK: - Called by the page

    @objc func pick(_ call: CAPPluginCall) {
        let photos = call.getBool("photos") ?? true
        let videos = call.getBool("videos") ?? true
        let limit = min(max(call.getInt("limit") ?? Self.mostFiles, 1), Self.mostFiles)
        guard photos || videos else {
            call.reject("Nothing can be chosen.", "NOTHING_ALLOWED")
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let screen = self.bridge?.viewController else {
                call.reject("The photo library could not be opened.", "UNAVAILABLE")
                return
            }
            if self.job?.choosing == true || screen.presentedViewController != nil {
                call.reject("The photo library is already open.", "BUSY")
                return
            }
            // Still preparing files for a page that was reloaded: stop, the new choice counts.
            if let old = self.job {
                old.cancelled = true
                old.loading?.cancel()
                old.call.reject("Another choice was started.", "REPLACED")
            }
            Self.emptyFolder()

            var settings = PHPickerConfiguration()
            settings.selectionLimit = limit
            settings.preferredAssetRepresentationMode = .compatible   // JPEG and H.264 instead of HEIC and HEVC
            settings.selection = .ordered
            if photos && videos {
                settings.filter = .any(of: [.images, .videos])
            } else {
                settings.filter = photos ? .images : .videos
            }
            let picker = PHPickerViewController(configuration: settings)
            picker.delegate = self
            self.job = Job(call)
            screen.present(picker, animated: true)
            picker.presentationController?.delegate = self
        }
    }

    @objc func read(_ call: CAPPluginCall) {
        guard let file = Self.file(call.getString("id")) else {
            call.reject("This file is no longer available.", "NOT_FOUND")
            return
        }
        let offset = max(call.getInt("offset") ?? 0, 0)
        let length = min(max(call.getInt("length") ?? Self.mostBytesPerPart, 1), Self.mostBytesPerPart)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(offset))
                let part = try handle.read(upToCount: length) ?? Data()
                call.resolve(["data": part.base64EncodedString()])
            } catch {
                call.reject("This file could not be read.", "READ_FAILED", error)
            }
        }
    }

    @objc func discard(_ call: CAPPluginCall) {
        for id in call.getArray("ids", String.self) ?? [] {
            if let file = Self.file(id) { try? FileManager.default.removeItem(at: file) }
        }
        call.resolve()
    }

    // MARK: - After choosing

    /// Empty when the person cancelled.
    private func chosen(_ results: [PHPickerResult]) {
        guard let job = job, job.choosing else { return }
        job.choosing = false
        prepare(ArraySlice(results.map { $0.itemProvider }), for: job)
    }

    /// One after the other: converting several large videos at once can use up the phone's memory.
    private func prepare(_ left: ArraySlice<NSItemProvider>, for job: Job) {
        guard !job.cancelled else { return }
        guard let provider = left.first else {
            self.job = nil
            job.call.resolve(["files": job.files, "failed": job.failed])
            return
        }
        let next: ([String: Any]?) -> Void = { [weak self] file in
            DispatchQueue.main.async {
                if let file = file { job.files.append(file) } else { job.failed += 1 }
                self?.prepare(left.dropFirst(), for: job)
            }
        }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        // Photos first: a Live Photo is posted as its picture.
        guard let type = types.first(where: { $0.conforms(to: .image) }) ?? types.first(where: { $0.conforms(to: .movie) }) else {
            next(nil)
            return
        }
        let name = provider.suggestedName
        job.loading = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, _ in
            // iOS deletes "source" when this block returns, so it is moved or converted here.
            next(source.flatMap { Self.keep($0, type: type, name: name) })
        }
    }

    private static func keep(_ source: URL, type: UTType, name: String?) -> [String: Any]? {
        let files = FileManager.default
        let id = UUID().uuidString
        let target = folder.appendingPathComponent(id)
        var kept = UTType(filenameExtension: source.pathExtension) ?? type
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if type.conforms(to: .image) && !webImages.contains(where: { kept.conforms(to: $0) }) {
                guard writeJpeg(from: source, to: target) else {
                    try? files.removeItem(at: target)
                    return nil
                }
                kept = .jpeg
            } else {
                try files.moveItem(at: source, to: target)
            }
            let size = (try files.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0 else {
                try? files.removeItem(at: target)
                return nil
            }
            let isImage = type.conforms(to: .image)
            let ending = kept == .jpeg ? "jpg" : (kept.preferredFilenameExtension ?? (isImage ? "jpg" : "mov"))
            let title = name ?? (isImage ? "Photo" : "Video")
            return [
                "id": id,
                "name": title.lowercased().hasSuffix(".\(ending)") ? title : "\(title).\(ending)",
                "type": kept.preferredMIMEType ?? (isImage ? "image/jpeg" : "video/quicktime"),
                "size": size
            ]
        } catch {
            try? files.removeItem(at: target)
            return nil
        }
    }

    /// Upright, and never the full 48 megapixels in memory.
    private static func writeJpeg(from source: URL, to target: URL) -> Bool {
        let reading: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ]
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(image, 0, reading as CFDictionary),
              let output = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let writing: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(output, picture, writing as CFDictionary)
        return CGImageDestinationFinalize(output)
    }

    // MARK: - Temporary files

    /// Only names made here (UUIDs) are accepted, so the page can never reach another file.
    private static func file(_ id: String?) -> URL? {
        guard let id = id, let uuid = UUID(uuidString: id) else { return nil }
        let file = folder.appendingPathComponent(uuid.uuidString)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    private static func emptyFolder() {
        try? FileManager.default.removeItem(at: folder)
    }
}

extension ViolaMediaPlugin: PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        chosen(results)
    }

    /// Closed by pulling the sheet down.
    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        chosen([])
    }
}
