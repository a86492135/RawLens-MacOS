// RawLens for macOS · Jingtian.W · GPL-3.0-only
import Foundation
import CryptoKit
import CoreServices

struct RawVersion: Comparable {
    let parts: [Int]
    init?(_ string: String) {
        let fields = string.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ part in
            !part.isEmpty && part.count <= 9 && part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        parts = fields.compactMap { Int($0) }
    }
    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

enum UpdateIssue: LocalizedError {
    case response, rateLimit, package, integrity, storage
    var errorDescription: String? {
        switch self {
        case .response: return "暂时无法获取 GitHub 正式版信息，请稍后重试。"
        case .rateLimit: return "GitHub 暂时限制了检查次数，请稍后重试。"
        case .package: return "此版本缺少可验证的 Apple 芯片安装包，请查看发布页。"
        case .integrity: return "安装包不完整或校验值不匹配，已丢弃本次下载。"
        case .storage: return "无法保存安装包，请检查下载文件夹的访问权限和可用空间。"
        }
    }
}

struct MacUpdate {
    static let repository = "a86492135/RawLens-MacOS"
    static let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releases = URL(string: "https://github.com/\(repository)/releases/latest")!
    let version: String
    let name: String
    let notes: String
    let url: URL
    let page: URL
    let bytes: Int64
    let digest: String

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name, state, browser_download_url: String
            let size: Int64
            let digest: String?
        }
        let tag_name: String
        let draft, prerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    static func parse(_ data: Data, current: String) throws -> Self? {
        guard data.count <= 2_000_000, let local = RawVersion(current),
              let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease else { throw UpdateIssue.response }
        let tag = release.tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let remote = RawVersion(version) else { throw UpdateIssue.response }
        guard remote > local else { return nil }
        let filename = "RawLens-\(version)-arm64.dmg"
        let path = "/\(repository)/releases/download/\(tag)/\(filename)"
        guard let file = release.assets.first(where: { $0.name == filename && $0.state == "uploaded" }),
              file.size > 0, file.size <= 512 * 1024 * 1024,
              let hash = file.digest?.lowercased(), hash.hasPrefix("sha256:"), hash.count == 71,
              hash.dropFirst(7).allSatisfy({ $0.isHexDigit }),
              file.browser_download_url.lowercased() == "https://github.com\(path)".lowercased(),
              let url = URL(string: file.browser_download_url),
              let page = URL(string: "https://github.com/\(repository)/releases/tag/\(tag)") else {
            throw UpdateIssue.package
        }
        // Treat release notes as plain text. Never open URLs from Markdown.
        let lines = (release.body ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
            .prefix(5).map { "• " + String($0.dropFirst(2)).replacingOccurrences(of: "**", with: "") }
        let notes = lines.isEmpty ? "新版已发布，可前往 GitHub 查看完整更新说明。" : lines.joined(separator: "\n\n")
        return Self(version: version, name: filename, notes: String(notes.prefix(1200)),
                    url: url, page: page, bytes: file.size, digest: String(hash.dropFirst(7)))
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()
    // GitHub may throttle unauthenticated API traffic shared by an entire network.
    // In that case resolve /latest on the same site's public release page. Only
    // accept the fixed tag and DMG formats. Never follow a link from release notes.
    struct PublicRelease {
        let version, name, digest, notes: String
        let page, url: URL
    }

    static func publicRelease(_ data: Data, page: URL, current: String) throws -> PublicRelease? {
        let tag = page.lastPathComponent
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let local = RawVersion(current), let remote = RawVersion(version),
              page.absoluteString.lowercased() == "https://github.com/\(repository)/releases/tag/\(tag)".lowercased()
            else { throw UpdateIssue.response }
        guard remote > local else { return nil }
        let name = "RawLens-\(version)-arm64.dmg"
        guard data.count < 4_000_000,
              let url = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(name)"),
              let html = String(data: data, encoding: .utf8),
              let marker = html.range(of: #"data-test-selector="body-content""#),
              let end = html.range(of: "</div>", range: marker.upperBound..<html.endIndex),
              end.lowerBound.utf16Offset(in: html) - marker.upperBound.utf16Offset(in: html) < 100_000
            else { throw UpdateIssue.package }
        let body = String(html[marker.upperBound..<end.lowerBound])
        guard body.contains(name),
              let digestRange = body.range(of: #"DMG SHA-256</strong></p>\s*<p><code>[a-fA-F0-9]{64}</code>"#,
                                          options: .regularExpression) else { throw UpdateIssue.package }
        let digest = body[digestRange].dropLast(7).suffix(64).lowercased()
        let points = body.components(separatedBy: "<li>").dropFirst().prefix(5).compactMap { segment -> String? in
            guard let stop = segment.range(of: "</li>") else { return nil }
            let text = segment[..<stop.lowerBound].replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return "• " + text.replacingOccurrences(of: "&amp;", with: "&")
        }
        let notes = points.isEmpty ? "新版已发布，可前往 GitHub 查看完整更新说明。" : points.joined(separator:"\n\n")
        return PublicRelease(version:version, name:name, digest:digest, notes:String(notes.prefix(1200)), page:page, url:url)
    }

    private static func checkPage(current: String) async throws -> Self? {
        try Task.checkCancellation()
        var request = URLRequest(url: releases, timeoutInterval: 15)
        request.setValue("RawLens-macOS/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: UpdateTransfer())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let page = http.url else { throw UpdateIssue.response }
        guard let item = try publicRelease(data, page: page, current: current) else { return nil }
        try Task.checkCancellation()
        // HEAD obtains the exact size without downloading the installer.
        var head = URLRequest(url: item.url, timeoutInterval: 15)
        head.httpMethod = "HEAD"
        head.setValue("RawLens-macOS/\(current)", forHTTPHeaderField: "User-Agent")
        let (_, headers) = try await session.data(for: head, delegate: UpdateTransfer())
        try Task.checkCancellation()
        guard let file = headers as? HTTPURLResponse, file.statusCode == 200, UpdateTransfer.allowed(file.url),
              file.expectedContentLength > 0, file.expectedContentLength <= 512 * 1024 * 1024
            else { throw UpdateIssue.package }
        return Self(version:item.version, name:item.name, notes:item.notes, url:item.url, page:item.page,
                    bytes:file.expectedContentLength, digest:item.digest)
    }

    static func check(current: String) async throws -> Self? {
        do { return try await checkAPI(current: current) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled || error.code == .notConnectedToInternet {
            throw error
        } catch UpdateIssue.package { throw UpdateIssue.package }
        catch { return try await checkPage(current: current) }
    }

    private static func checkAPI(current: String) async throws -> Self? {
        var request = URLRequest(url: latest, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("RawLens-macOS/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: UpdateTransfer())
        guard let http = response as? HTTPURLResponse, http.url?.host == "api.github.com"
            else { throw UpdateIssue.response }
        if [403,429].contains(http.statusCode) { throw UpdateIssue.rateLimit }
        guard http.statusCode == 200 else { throw UpdateIssue.response }
        try Task.checkCancellation()
        return try parse(data, current: current)
    }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let transfer = UpdateTransfer(expected: bytes, progress: progress)
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.setValue("RawLens-macOS", forHTTPHeaderField: "User-Agent")
        let (temporary, response) = try await Self.session.download(for: request, delegate: transfer)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              UpdateTransfer.allowed(http.url) else { throw UpdateIssue.response }
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            else { throw UpdateIssue.storage }
        return try save(temporary, in: folder)
    }

    private func matches(_ file: URL) throws -> Bool {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true,
              Int64(values.fileSize ?? -1) == bytes else { return false }
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        var sha = SHA256()
        while let chunk = try reader.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            sha.update(data: chunk)
        }
        return sha.finalize().map { String(format:"%02x",$0) }.joined() == digest
    }

    func save(_ temporary: URL, in folder: URL) throws -> URL {
        guard try matches(temporary) else { throw UpdateIssue.integrity }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let origin: [String:Any] = [
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
                kLSQuarantineOriginURLKey as String: page,
                kLSQuarantineDataURLKey as String: url
            ]
            try (temporary as NSURL).setResourceValue(origin, forKey: .quarantinePropertiesKey)
            for i in 1...999 {
                try Task.checkCancellation()
                let suffix = i == 1 ? "" : " (\(i))"
                let target = folder.appendingPathComponent(String(name.dropLast(4)) + suffix + ".dmg")
                if fm.fileExists(atPath: target.path) {
                    if (try? matches(target)) == true { return target }
                    continue
                }
                do {
                    try fm.moveItem(at: temporary, to: target)
                    return target
                } catch CocoaError.fileWriteFileExists { continue }
            }
        } catch is CancellationError { throw CancellationError() }
        catch { throw UpdateIssue.storage }
        throw UpdateIssue.storage
    }
}

private final class UpdateTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let expected: Int64
    let progress: @Sendable (Double) -> Void
    init(expected: Int64 = 0, progress: @escaping @Sendable (Double) -> Void = { _ in }) {
        self.expected = expected
        self.progress = progress
    }
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return ["api.github.com","github.com","release-assets.githubusercontent.com",
                "objects.githubusercontent.com","github-releases.githubusercontent.com"].contains(host)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard Self.allowed(request.url) else { completionHandler(nil); return }
        var next = request
        if task.originalRequest?.httpMethod == "HEAD" { next.httpMethod = "HEAD" }
        completionHandler(next)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite estimate: Int64) {
        guard expected > 0 else { return }
        if total > expected { downloadTask.cancel(); return }
        progress(Double(total)/Double(expected))
    }
}

