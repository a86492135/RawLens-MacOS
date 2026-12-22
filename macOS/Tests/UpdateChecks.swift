// RawLens for macOS · Jingtian.W · GPL-3.0-only
import Foundation

@main enum UpdateChecks {
    static func main() throws {
        let name = "RawLens-2.0.10-arm64.dmg"
        let address = "https://github.com/a86492135/RawLens-macOS/releases/download/v2.0.10/\(name)"
        let hash = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        func release(_ edits: [String:Any] = [:], asset: [String:Any] = [:]) throws -> Data {
            let base: [String:Any] = ["name": name, "state": "uploaded", "size": 3,
                                      "digest": hash, "browser_download_url": address]
            let properties: [String:Any] = ["tag_name":"v2.0.10","draft":false,"prerelease":false,
                "body":"# Release\n- **下载** 新版\n- 第二项", "assets":[base.merging(asset) { _, new in new }]]
            return try JSONSerialization.data(withJSONObject: properties.merging(edits) { _, new in new })
        }
        func rejects(_ data: Data) {
            do {
                _ = try MacUpdate.parse(data, current: "2.0.9")
                preconditionFailure("Unexpected release accepted")
            } catch is UpdateIssue {} catch { preconditionFailure("\(error)") }
        }
        let metadata = try release()
        guard let update = try MacUpdate.parse(metadata, current: "2.0.9") else { fatalError() }
        precondition(update.version == "2.0.10" && update.name == name && update.notes == "• 下载 新版\n\n• 第二项")
        for local in ["2.0.10","2.0.11","2.1.0","3.0.0"] {
            let result = try MacUpdate.parse(metadata, current: local)
            precondition(result == nil)
        }
        for version in ["v2.0.11-beta", "v2.0", "2..4", "../2.0.11", "v+2.0.11", "latest"] {
            rejects(try release(["tag_name":version]))
        }
        rejects(try release(["draft":true]))
        rejects(try release(["prerelease":true]))
        rejects(try release(["assets":[]]))
        rejects(Data("not JSON".utf8))
        rejects(try release(asset:["digest":NSNull()]))
        rejects(try release(asset:["digest":"sha256:1234"]))
        rejects(try release(asset:["name":"RawLens-2.0.10-intel.dmg"]))
        rejects(try release(asset:["size":0]))
        rejects(try release(asset:["size":600 * 1024 * 1024]))
        rejects(try release(asset:["state":"open"]))
        for host in ["http://github.com","https://github.com.example.org","https://github.com@invalid.test"] {
            rejects(try release(asset:["browser_download_url":address.replacingOccurrences(of:"https://github.com",with:host)]))
        }
        let page = update.page
        let html = """
        <div data-test-selector="body-content" class="markdown-body">
        <ul><li><strong>下载</strong> 新版</li><li>第二项</li></ul>
        <p><strong>\(name)</strong></p>
        <p><strong>DMG SHA-256</strong></p>
        <p><code>\(hash.dropFirst(7))</code></p>
        </div>
        """
        let fallback = try MacUpdate.publicRelease(Data(html.utf8), page:page, current:"2.0.9")
        precondition(fallback?.digest == update.digest && fallback?.notes == update.notes)
        precondition(fallback?.url.absoluteString.lowercased() == address.lowercased())
        let newer = try MacUpdate.publicRelease(Data(html.utf8), page:page, current:"2.0.11")
        precondition(newer == nil)
        for (text,location) in [
            (html, URL(string:"https://example.com/a86492135/RawLens-MacOS/releases/tag/v2.0.10")!),
            (html.replacingOccurrences(of:"SHA-256",with:"unknown"),page),
            (html.replacingOccurrences(of:name,with:"another.dmg"),page),
            (html.replacingOccurrences(of:"ba7816",with:"nothex"),page)
        ] {
            do {
                _ = try MacUpdate.publicRelease(Data(text.utf8), page:location, current:"2.0.9")
                preconditionFailure("Invalid release page accepted")
            } catch is UpdateIssue {}
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir) }
        let temp = dir.appendingPathComponent("transfer")
        let target = dir.appendingPathComponent(name)
        for bad in ["xyz", "ab", "abcd"] {
            try Data(bad.utf8).write(to:temp)
            do {
                _ = try update.save(temp,in:dir)
                preconditionFailure("Corrupt transfer saved")
            } catch UpdateIssue.integrity {}
            precondition(!fm.fileExists(atPath:target.path))
        }
        try Data("user".utf8).write(to:target)
        try Data("abc".utf8).write(to:temp)
        let saved = try update.save(temp,in:dir)
        precondition(saved.lastPathComponent == "RawLens-2.0.10-arm64 (2).dmg")
        let existing = try Data(contentsOf:target)
        precondition(existing == Data("user".utf8))
        let flags = try saved.resourceValues(forKeys:[.quarantinePropertiesKey])
        precondition(flags.quarantineProperties != nil)
        try Data("abc".utf8).write(to:temp)
        let reused = try update.save(temp,in:dir)
        precondition(reused == saved)
        print("PASS · GitHub release selection, version order, trusted URLs, SHA-256, quarantine and duplicate downloads")
    }
}
