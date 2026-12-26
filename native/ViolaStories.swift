import Capacitor
import CryptoKit
import Foundation

/// New stories are on the iPhone before anyone opens the app. The server's silent push brings a ticket (StoryAhead.php);
/// with it the app downloads what it does not have yet, and the page takes the files from here instead of the network
/// (violaStory in native/bridge.js). iOS decides when silent pushes arrive, and sends none after the app was closed by hand.
actor ViolaStories {
    static let shared = ViolaStories()
    private static let page = URL(string: "https://workspace.violakrd.com/clients-calendar/workspace/")!
    private static let fileLimit = 40 * 1024 * 1024
    private static let allLimit = 200 * 1024 * 1024

    private struct List: Decodable { let files: [Item] }
    private struct Item: Decodable { let path: String; let type: String }
    private var signedOut = 0

    static var folder: URL {
        var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("stories", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            // Readable while the iPhone is locked, because silent pushes come then too.
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        return folder
    }

    static func file(_ path: String) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    static func size(_ file: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0 }

    /// iOS gives about 30 seconds. What is complete stays; the next push or the open app fetches the rest.
    func fetch(ticket: String) async {
        let until = Date().addingTimeInterval(24), round = signedOut
        guard let answer = try? await URLSession.shared.data(for: request("stories/ahead/phone", ticket, until)), (answer.1 as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONDecoder().decode(List.self, from: answer.0), round == signedOut else { return }
        let files = FileManager.default
        let names = Set(list.files.map { Self.file($0.path).lastPathComponent })
        // Deleted, expired or not shared any more.
        let here = (try? files.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        for old in here where !names.contains(old.deletingPathExtension().lastPathComponent) { try? files.removeItem(at: old) }
        var room = Self.allLimit - here.reduce(0) { $0 + Self.size($1) }
        for item in list.files {
            let target = Self.file(item.path)
            if files.fileExists(atPath: target.path) { continue }
            guard until.timeIntervalSinceNow > 1 else { return }
            // "stories/12/media" is asked for as "stories/ahead/12/media": the ticket opens only that address.
            let address = "stories/ahead/" + item.path.dropFirst("stories/".count)
            guard let (part, response) = try? await URLSession.shared.download(for: request(address, ticket, until)) else { continue }
            let size = Self.size(part)
            guard round == signedOut, (response as? HTTPURLResponse)?.statusCode == 200, size > 0, size <= min(room, Self.fileLimit) else { try? files.removeItem(at: part); continue }
            do {
                try Data(item.type.utf8).write(to: target.appendingPathExtension("type"))
                try files.moveItem(at: part, to: target)
                try? files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
                room -= size
            } catch { NSLog("viola-stories: not kept, %@", "\(error)") }
        }
    }

    func clear() {
        signedOut += 1
        try? FileManager.default.removeItem(at: Self.folder)
    }

    private func request(_ path: String, _ ticket: String, _ until: Date) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: Self.page)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: max(2, until.timeIntervalSinceNow))
        request.setValue(ticket, forHTTPHeaderField: "X-Story-Ticket")
        request.setValue("application/json, */*", forHTTPHeaderField: "Accept")
        return request
    }
}

/// The page's side of it, see "Stories" in native/bridge.js.
@objc(ViolaStoriesPlugin)
public class ViolaStoriesPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ViolaStoriesPlugin"
    public let jsName = "ViolaStories"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "find", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "read", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    @objc func find(_ call: CAPPluginCall) {
        let file = ViolaStories.file(call.getString("path") ?? "")
        let type = try? String(contentsOf: file.appendingPathExtension("type"), encoding: .utf8)
        call.resolve(["size": type == nil ? 0 : ViolaStories.size(file), "type": type ?? ""])
    }

    @objc func read(_ call: CAPPluginCall) {
        let file = ViolaStories.file(call.getString("path") ?? "")
        let offset = max(call.getInt("offset") ?? 0, 0), length = min(max(call.getInt("length") ?? 1, 1), 2 * 1024 * 1024)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(offset))
                call.resolve(["data": (try handle.read(upToCount: length) ?? Data()).base64EncodedString()])
            } catch { call.reject("This story is no longer available.", "READ_FAILED", error) }
        }
    }

    @objc func clear(_ call: CAPPluginCall) { Task { await ViolaStories.shared.clear(); call.resolve() } }
}
