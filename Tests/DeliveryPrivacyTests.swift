import Foundation

extension Regression {
    static func deliveryPrivacyTests(_ root: URL, sample: URL) throws {
        let fm = FileManager.default
        let source = root.appendingPathComponent("PrivateSource")
        let output = root.appendingPathComponent("PrivateDestination")
        let nested = source.appendingPathComponent("场景 A")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let file = nested.appendingPathComponent("4 #1.jpg")
        let side = nested.appendingPathComponent("4 #1.xmp")
        try fm.copyItem(at: sample, to: file)
        try PhotoRatingMetadata.writeSidecar(.four, merging: nil, to: side)
        let photo = try PhotoLibrary.scan(source).photos.first!
        let id = photo.id
        var missing = photo
        missing.relativePath = "PrivateMissing.jpg"
        try fm.copyItem(at: file, to: source.appendingPathComponent(missing.id))
        missing = try PhotoLibrary.scan(source).photos.first { $0.id == missing.id }!
        try fm.removeItem(at: missing.url)
        let export = try PhotoLibrary.export([photo, missing], from: source, to: output, folderLabel: "PrivateLabel",
                                             ratings: [id: .four], sourceSidecars: [id: side], edited: [])
        let data = try Data(contentsOf: export.manifest!)
        let json = String(decoding: data, as: UTF8.self)
        let receipt = try JSONDecoder().decode(DeliveryManifest.self, from: data)
        check(receipt.version == 1 && receipt.failures == [.copy] && export.failures == [missing.id],
              "delivery uses fixed failure codes while local results retain filenames")
        check(!["file:", root.path, "PrivateSource", "PrivateDestination", "PrivateMissing", "PrivateLabel",
                "source", "destination", "localizedDescription"].contains(where: json.contains),
              "no source, destination or private error details in public manifest")
        check(Set(receipt.entries.map(\.path)) == ["场景 A/4 #1.jpg", "场景 A/4 #1.xmp"]
              && receipt.entries.first(where: { $0.kind == .original })?.rating == 4,
              "relative JPEG and XMP names preserve Unicode, spaces, special characters and rating")
        for entry in receipt.entries {
            check(try FileProof.digest(export.folder.appendingPathComponent(entry.path)) == entry.digest,
                  "relative delivery path resolves to verified bytes")
        }
        let badSide = source.appendingPathComponent("PrivateMissing.xmp")
        let failed = try PhotoLibrary.export([photo], from: source, to: output, folderLabel: "PrivateLabel",
                                             sourceSidecars: [id: badSide], edited: [])
        let failedData = try Data(contentsOf: failed.manifest!)
        let failure = try JSONDecoder().decode(DeliveryManifest.self, from: failedData)
        check(failure.failures == [.metadata] && failure.entries.isEmpty
              && !String(decoding: failedData, as: UTF8.self).contains("Private"),
              "sidecar errors reveal no system paths or failed file names")
        for path in ["../outside.jpg", "/absolute.jpg", "a/../../b.jpg", "file:///private/a.jpg"] {
            var invalid = photo
            invalid.relativePath = path
            do {
                _ = try PhotoLibrary.export([invalid], from: source, to: output, folderLabel: "invalid")
                check(false, "unsafe export path accepted")
            } catch is StudioError { check(true, "reject unsafe relative path before copying") }
        }
        var receiptCheck = DeliveryManifest()
        do {
            try receiptCheck.record(file, in: output, digest: "", kind: .original)
            check(false, "outside file accepted")
        } catch is StudioError { check(true, "manifest refuses files outside delivery folder") }
        let internalLog = TransferReceipt(entries: [.init(source: file, destination: output, digest: "", result: "local")])
        let restored = try JSONDecoder().decode(TransferReceipt.self, from: JSONEncoder().encode(internalLog))
        check(restored.entries.first?.source == file && restored.entries.first?.destination == output,
              "local recovery receipt keeps original URLs")
    }
}
