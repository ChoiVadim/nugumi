import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// `gizmate.image`: reading a picture's facts and writing a new picture from
/// it (another format, smaller, lighter), the way Preview's Export does. The
/// original is never touched.
enum ImageComponent: WebGizmoComponent {
    static let namespace = "image"

    static let js = """
        image: {
          info: (path) => post('image.info', { path: String(path) }),
          convert: (path, options = {}) => post('image.convert', { path: String(path), ...options }),
          gif: (video, options = {}) => post('image.gif', { path: String(video), ...options }),
          join: (paths, options = {}) => post('image.join', { paths: [].concat(paths).map(String), ...options }),
        },
    """

    static let docs = """
    // Pictures (PNG, JPEG, HEIC, TIFF, GIF, WebP and RAW in; the original is never changed)
    image.info(path): Promise<{width, height, type, frames, taken?, camera?, latitude?, longitude?}>   // pixels; taken: ms, from EXIF
    image.convert(path, {to?: 'jpg' | 'png' | 'heic' | 'tiff' | 'gif', maxSize?, width?, quality?: 0–1, metadata?: false, out?}?): Promise<path>
        // keeps the photo's EXIF, camera and place unless metadata: false
        // a new file: maxSize fits the longer side, width keeps the proportions; turned upright by its EXIF;
        // out: where to write it (never overwrites, "name 2.jpg"), else a temporary folder
    image.gif(video, {start?, end?, fps?: 12, width?: 600, out?}?): Promise<path>   // part of a movie as an animated GIF that loops;
        // start and end in seconds (default the whole movie, at most 30 s of it)
    image.join(paths, {direction?: 'down' | 'right', overlap?: 'auto' | pixels, out?}?): Promise<path>   // one PNG of them in order;
        // down with overlap 'auto' (the default) finds where each picture repeats the one before and joins there, below any
        // header that stays put: screenshots of a page scrolled with pointer.scroll become the whole page
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let url = WebGizmoBridge.url(call.string("path"), in: call.instance.gizmo)
        if call.name == "gif" { return try await gif(call, url) }
        if call.name == "join" { return try join(call) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw WebGizmo.Problem("image.\(call.name): \(url.path) is not a picture")
        }
        switch call.name {
        case "info":
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            var width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0, height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
            if orientation >= 5 { swap(&width, &height) } // stored sideways
            var out: [String: Any] = ["width": width, "height": height, "frames": CGImageSourceGetCount(source),
                                      "type": UTType(CGImageSourceGetType(source) as String? ?? "")?.preferredFilenameExtension ?? ""]
            if let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                let format = DateFormatter()
                format.dateFormat = "yyyy:MM:dd HH:mm:ss"
                format.locale = Locale(identifier: "en_US_POSIX")
                if let date = format.date(from: taken) { out["taken"] = date.timeIntervalSince1970 * 1000 }
            }
            if let model = tiff[kCGImagePropertyTIFFModel] as? String { out["camera"] = model }
            if let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
                out["latitude"] = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -lat : lat
                out["longitude"] = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -lon : lon
            }
            return out
        case "convert":
            let ext = (call.args["to"] as? String ?? url.pathExtension).lowercased()
            let types: [String: UTType] = ["jpg": .jpeg, "jpeg": .jpeg, "png": .png, "heic": .heic, "tiff": .tiff, "tif": .tiff, "gif": .gif]
            guard let type = types[ext] else { throw WebGizmo.Problem("image.convert: to is jpg, png, heic, tiff or gif") }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            var longest = max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
            if let size = call.args["maxSize"] as? Int { longest = min(longest, size) }
            if let width = call.number("width"), var w = properties[kCGImagePropertyPixelWidth] as? Double,
               var h = properties[kCGImagePropertyPixelHeight] as? Double, w > 0 {
                // width is of the picture as seen, upright: a photo stored sideways swaps its sides first.
                if properties[kCGImagePropertyOrientation] as? Int ?? 1 >= 5 { swap(&w, &h) }
                longest = Int(width * max(w, h) / w)
            }
            // The thumbnail path scales and applies the EXIF turn in one go, at any size up to the original.
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: max(longest, 1)]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw WebGizmo.Problem("image.convert: \(url.lastPathComponent) could not be read")
            }
            let name = url.deletingPathExtension().lastPathComponent + "." + (ext == "jpeg" ? "jpg" : ext)
            guard let target = try output(call, name: name) else { return call.string("out") }
            guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else {
                throw WebGizmo.Problem("image.convert: cannot write \(ext) here")
            }
            // The original's EXIF, GPS and camera come along (Preview's Export keeps them too), now upright.
            var keep: [CFString: Any] = call.args["metadata"] as? Bool == false ? [:] : properties
            keep[kCGImagePropertyOrientation] = 1
            if var tiff = keep[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; keep[kCGImagePropertyTIFFDictionary] = tiff }
            [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].forEach { keep.removeValue(forKey: $0) }
            keep[kCGImageDestinationLossyCompressionQuality] = call.number("quality") ?? 0.85
            CGImageDestinationAddImage(destination, image, keep as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw WebGizmo.Problem("image.convert: writing \(target.path) failed") }
            return target.path
        default:
            throw call.unknown()
        }
    }

    private static func gif(_ call: WebGizmoCall, _ url: URL) async throws -> Any? {
        let asset = AVURLAsset(url: url)
        guard let length = try? await asset.load(.duration).seconds else { throw WebGizmo.Problem("image.gif: \(url.lastPathComponent) is not a movie this Mac can open") }
        guard length.isFinite, length > 0 else { throw WebGizmo.Problem("image.gif: \(url.lastPathComponent) is not a movie") }
        let start = max(call.number("start") ?? 0, 0), end = min(call.number("end") ?? length, length, start + 30)
        let fps = min(max(call.number("fps") ?? 12, 1), 30)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: call.number("width") ?? 600, height: 0)
        let tolerance = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let times = stride(from: start, to: end, by: 1 / fps).map { CMTime(seconds: $0, preferredTimescale: 600) }
        guard !times.isEmpty else { throw WebGizmo.Problem("image.gif: end comes before start") }
        guard let target = try output(call, name: url.deletingPathExtension().lastPathComponent + ".gif") else { return call.string("out") }
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.gif.identifier as CFString, times.count, nil) else {
            throw WebGizmo.Problem("image.gif: cannot write \(target.path)")
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        for time in times {
            let image = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, image, frame)
        }
        guard CGImageDestinationFinalize(destination) else { throw WebGizmo.Problem("image.gif: writing \(target.path) failed") }
        return target.path
    }

    private static func join(_ call: WebGizmoCall) throws -> Any? {
        let urls = (call.args["paths"] as? [String] ?? []).map { WebGizmoBridge.url($0, in: call.instance.gizmo) }
        guard urls.count >= 2 else { throw WebGizmo.Problem("image.join: give two pictures or more") }
        let images = try urls.map { url -> CGImage in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw WebGizmo.Problem("image.join: \(url.lastPathComponent) is not a picture")
            }
            return image
        }
        let down = call.string("direction") != "right"
        // Rows each picture keeps: [top, bottom). A fixed overlap drops that many from each next one's top.
        var keep = images.map { (top: 0, bottom: down ? $0.height : $0.width) }
        if down {
            let fixed = call.args["overlap"] as? Int
            let rows = fixed == nil ? images.map(rowHashes) : []
            for index in 1..<images.count {
                if let fixed { keep[index].top = min(fixed, images[index].height); continue }
                if let (cut, from) = seam(rows[index - 1], after: keep[index - 1].top, rows[index]) {
                    keep[index - 1].bottom = cut
                    keep[index].top = from
                }
            }
        }
        let width = down ? images.map(\.width).max()! : keep.reduce(0) { $0 + $1.bottom - $1.top }
        let height = down ? keep.reduce(0) { $0 + $1.bottom - $1.top } : images.map(\.height).max()!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw WebGizmo.Problem("image.join: \(width)×\(height) is too big to draw")
        }
        var offset = 0
        for (image, part) in zip(images, keep) {
            let length = part.bottom - part.top
            let crop = down ? CGRect(x: 0, y: part.top, width: image.width, height: length) : CGRect(x: part.top, y: 0, width: length, height: image.height)
            guard let piece = image.cropping(to: crop) else { continue }
            // Core Graphics counts up from the bottom; the first picture goes on top.
            let place = down ? CGRect(x: 0, y: height - offset - length, width: piece.width, height: length)
                : CGRect(x: offset, y: height - piece.height, width: length, height: piece.height)
            context.draw(piece, in: place)
            offset += length
        }
        guard let joined = context.makeImage(), let target = try output(call, name: urls[0].deletingPathExtension().lastPathComponent + " joined.png") else {
            return call.string("out")
        }
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw WebGizmo.Problem("image.join: cannot write \(target.path)")
        }
        CGImageDestinationAddImage(destination, joined, nil)
        guard CGImageDestinationFinalize(destination) else { throw WebGizmo.Problem("image.join: writing \(target.path) failed") }
        return target.path
    }

    /// A hash per row of a picture, over its middle columns (a scroll bar or an edge can differ between shots).
    private static func rowHashes(_ image: CGImage) -> [UInt64] {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return (0..<height).map { row in
            var hash: UInt64 = 0xcbf29ce484222325
            for x in stride(from: width / 10, to: width * 85 / 100, by: 2) {
                let at = (row * width + x) * 4
                for channel in 0..<3 { hash = (hash ^ UInt64(bytes[at + channel])) &* 0x100000001b3 }
            }
            return hash
        }
    }

    /// Where `b` repeats the bottom of `a`: a band of 12 rows a quarter of the way down `b` (below a header that
    /// stays put), found in `a` from the bottom up. Returns the row `a` stops at and the row `b` continues from.
    nonisolated static func seam(_ a: [UInt64], after top: Int, _ b: [UInt64]) -> (Int, Int)? {
        let band = 12
        var start = b.count / 4
        // A band of one colour matches anywhere: move down to rows that vary.
        while start + band < b.count, Set(b[start..<start + band]).count < 3 { start += band }
        guard start + band <= b.count, a.count >= band else { return nil }
        let wanted = Array(b[start..<start + band])
        for row in stride(from: a.count - band, through: max(top, 0), by: -1) where Array(a[row..<row + band]) == wanted {
            return (row, start)
        }
        return nil
    }

    /// Where a new file goes: `out` (a folder, or a file name; never over an existing file), else a fresh
    /// temporary folder. nil in a preview asked to write somewhere real.
    static func output(_ call: WebGizmoCall, name: String) throws -> URL? {
        let manager = FileManager.default
        guard let out = call.args["out"] as? String else {
            let folder = manager.temporaryDirectory.appending(path: "gizmate-\(call.instance.gizmo.id)-\(UUID().uuidString.prefix(8))")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appending(path: name)
        }
        let wanted = WebGizmoBridge.url(out, in: call.instance.gizmo)
        let isFolder = out.hasSuffix("/") || (try? wanted.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let folder = isFolder ? wanted : wanted.deletingLastPathComponent()
        let file = isFolder ? folder.appending(path: name) : wanted
        guard call.acts("write \(file.path)") else { return nil }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        return FolderHubDrop.destination(for: file, in: folder) { manager.fileExists(atPath: $0.path) }
    }
}
