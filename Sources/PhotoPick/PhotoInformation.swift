import Foundation
import ImageIO

struct PhotoInformation: Sendable, Codable {
    let width: Int?
    let height: Int?
    let captureTime: String?
    let captureSubseconds: TimeInterval
    let camera: String?
    let lens: String?
    let aperture: Double?
    let exposure: Double?
    let iso: Int?
    let focalLength: Double?

    static func read(_ url: URL) -> Self? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return read(source)
    }

    static func read(_ source: CGImageSource) -> Self? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(
                  source, CGImageSourceGetPrimaryImageIndex(source), nil
              ) as? [CFString: Any] else { return nil }

        let (width, height) = dimensions(in: properties)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let make = cleaned(tiff[kCGImagePropertyTIFFMake])
        let model = cleaned(tiff[kCGImagePropertyTIFFModel])
        let camera: String?
        if let make, let model, !model.lowercased().hasPrefix(make.lowercased()) {
            camera = "\(make) \(model)"
        } else {
            camera = model ?? make
        }
        let captureTime = cleaned(exif[kCGImagePropertyExifDateTimeOriginal])
            ?? cleaned(exif[kCGImagePropertyExifDateTimeDigitized])
        let subsecondKey = exif[kCGImagePropertyExifDateTimeOriginal] == nil
            ? kCGImagePropertyExifSubsecTimeDigitized : kCGImagePropertyExifSubsecTimeOriginal
        let subsecond = cleaned(exif[subsecondKey]) ?? (exif[subsecondKey] as? NSNumber)?.stringValue
        let fraction = subsecond.flatMap { Double("0." + $0) } ?? 0
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
            ?? (exif[kCGImagePropertyExifISOSpeed] as? Int)

        return Self(
            width: width, height: height, captureTime: formatCaptureTime(captureTime),
            captureSubseconds: fraction, camera: camera,
            lens: cleaned(exif[kCGImagePropertyExifLensModel]) ?? cleaned(aux[kCGImagePropertyExifAuxLensModel]),
            aperture: positiveNumber(exif[kCGImagePropertyExifFNumber]),
            exposure: positiveNumber(exif[kCGImagePropertyExifExposureTime]),
            iso: iso.flatMap { $0 > 0 ? $0 : nil },
            focalLength: positiveNumber(exif[kCGImagePropertyExifFocalLength])
        )
    }

    static func dimensions(in properties: [CFString: Any]) -> (Int?, Int?) {
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let normalWidth = properties[kCGImagePropertyPixelWidth] as? Int
        let normalHeight = properties[kCGImagePropertyPixelHeight] as? Int
        return (5...8).contains(orientation) ? (normalHeight, normalWidth) : (normalWidth, normalHeight)
    }

    private static func cleaned(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let stripped = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    private static func positiveNumber(_ value: Any?) -> Double? {
        guard let number = value as? Double, number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func formatCaptureTime(_ time: String?) -> String? {
        guard let time, let separator = time.firstIndex(of: " ") else { return time }
        return time[..<separator].replacingOccurrences(of: ":", with: "-") + time[separator...]
    }
}
