import Foundation

// Public exports never encode TransferReceipt, which contains private recovery URLs.
struct DeliveryManifest: Codable {
    enum Kind: String, Codable { case original, embeddedRating, xmp }
    enum Failure: String, Codable { case copy, metadata, verification }

    struct Entry: Codable {
        let path: String
        let digest: String
        let kind: Kind
        let rating: Int?
    }

    private(set) var version = 1
    private(set) var entries: [Entry] = []
    var failures: [Failure] = []

    static func validate(_ relativePath: String) throws {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              !relativePath.contains("\0") else {
            throw StudioError("导出文件相对路径无效。")
        }
    }

    mutating func record(_ file: URL, in folder: URL, digest: String, kind: Kind, rating: PhotoRating? = nil) throws {
        let base = folder.standardizedFileURL.pathComponents
        let components = file.standardizedFileURL.pathComponents
        guard components.starts(with: base) else { throw StudioError("文件不在交付目录内。") }
        let path = components.dropFirst(base.count).joined(separator: "/")
        try Self.validate(path)
        entries.append(Entry(path: path, digest: digest, kind: kind, rating: rating?.rawValue))
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
