import Flutter
import UIKit
import CoreImage

/// 原生后台媒体加工引擎（运行在独立 IO 队列）。
/// 负责方向矫正、画幅裁剪、双尺寸缩放与自定义图片水印合成。
final class NativeMediaProcessor {
    private static let watermarkCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        return cache
    }()
    private static let ciContext = CIContext(options: nil)

    static func processPixelBuffer(
        _ pixelBuffer: CVPixelBuffer,
        aspectRatio: String,
        options: [String: Any]?
    ) throws -> [String: Any] {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            throw NSError(domain: "CoreCamera", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to render CVPixelBuffer"])
        }
        let uiImage = UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
        return try processImage(uiImage, aspectRatio: aspectRatio, options: options)
    }

    static func processPhotoData(
        _ data: Data,
        aspectRatio: String,
        options: [String: Any]?
    ) throws -> [String: Any] {
        guard let rawImage = UIImage(data: data) else {
            throw NSError(domain: "CoreCamera", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to decode photo data"])
        }
        let uprightImage = normalizeOrientation(rawImage)
        return try processImage(uprightImage, aspectRatio: aspectRatio, options: options)
    }

    private static func processImage(
        _ image: UIImage,
        aspectRatio: String,
        options: [String: Any]?
    ) throws -> [String: Any] {
        var working = image
        let cropToAspect = (options?["cropToAspectRatio"] as? Bool) ?? true
        if cropToAspect && aspectRatio == "1:1" {
            working = cropSquare(working)
        }

        let quality = max(1, min(100, (options?["quality"] as? NSNumber)?.intValue ?? 92))
        let archiveMaxSide = (options?["archiveMaxSide"] as? NSNumber)?.intValue
        let thumbnailMaxSide = (options?["thumbnailMaxSide"] as? NSNumber)?.intValue
        let watermarkMap = options?["watermark"] as? [String: Any]

        var mainImage = working
        if let maxSide = archiveMaxSide, maxSide > 0 {
            mainImage = resizeMaxSide(mainImage, maxSide: CGFloat(maxSide))
        }

        let applyWatermarkToThumb = (watermarkMap?["applyToThumbnail"] as? Bool) ?? false
        var thumbImage: UIImage?

        if let thumbMax = thumbnailMaxSide, thumbMax > 0 {
            if applyWatermarkToThumb, let wm = watermarkMap {
                mainImage = applyWatermark(to: mainImage, config: wm)
                thumbImage = resizeMaxSide(mainImage, maxSide: CGFloat(thumbMax))
            } else {
                thumbImage = resizeMaxSide(mainImage, maxSide: CGFloat(thumbMax))
                if let wm = watermarkMap {
                    mainImage = applyWatermark(to: mainImage, config: wm)
                }
            }
        } else if let wm = watermarkMap {
            mainImage = applyWatermark(to: mainImage, config: wm)
        }

        let compressionQuality = CGFloat(quality) / 100.0
        guard let mainData = mainImage.jpegData(compressionQuality: compressionQuality) else {
            throw NSError(domain: "CoreCamera", code: -3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode JPEG"])
        }

        let tempDir = FileManager.default.temporaryDirectory
        let mainUrl = tempDir.appendingPathComponent("CAP_\(UUID().uuidString).jpg")
        try mainData.write(to: mainUrl)

        let outWidth = mainImage.cgImage?.width ?? Int(round(mainImage.size.width * mainImage.scale))
        let outHeight = mainImage.cgImage?.height ?? Int(round(mainImage.size.height * mainImage.scale))
        var result: [String: Any] = [
            "mainPath": mainUrl.path,
            "width": outWidth,
            "height": outHeight
        ]

        if let thumb = thumbImage,
           let thumbData = thumb.jpegData(compressionQuality: min(compressionQuality, 0.85)) {
            let thumbUrl = tempDir.appendingPathComponent("THUMB_\(UUID().uuidString).jpg")
            try thumbData.write(to: thumbUrl)
            result["thumbnailPath"] = thumbUrl.path
        }

        return result
    }

    private static func applyWatermark(to base: UIImage, config: [String: Any]) -> UIImage {
        guard let wmImage = loadWatermarkImage(config: config),
              wmImage.size.width > 0,
              wmImage.size.height > 0 else {
            return base
        }

        let alignment = config["alignment"] as? String ?? "bottomRight"
        let widthFraction = CGFloat((config["widthFraction"] as? NSNumber)?.doubleValue ?? 0.25)
        let marginFraction = CGFloat((config["marginFraction"] as? NSNumber)?.doubleValue ?? 0.03)
        let opacity = CGFloat((config["opacity"] as? NSNumber)?.doubleValue ?? 1.0)

        let baseSize = base.size
        let targetW = max(1.0, baseSize.width * widthFraction)
        let targetH = max(1.0, targetW * (wmImage.size.height / wmImage.size.width))
        let margin = min(baseSize.width, baseSize.height) * marginFraction

        let originX: CGFloat
        let originY: CGFloat
        switch alignment {
        case "topLeft":
            originX = margin
            originY = margin
        case "topRight":
            originX = baseSize.width - targetW - margin
            originY = margin
        case "bottomLeft":
            originX = margin
            originY = baseSize.height - targetH - margin
        case "center":
            originX = (baseSize.width - targetW) / 2.0
            originY = (baseSize.height - targetH) / 2.0
        default: // bottomRight
            originX = baseSize.width - targetW - margin
            originY = baseSize.height - targetH - margin
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: baseSize, format: format)
        return renderer.image { _ in
            base.draw(in: CGRect(origin: .zero, size: baseSize))
            wmImage.draw(
                in: CGRect(x: originX, y: originY, width: targetW, height: targetH),
                blendMode: .normal,
                alpha: opacity
            )
        }
    }

    private static func loadWatermarkImage(config: [String: Any]) -> UIImage? {
        if let typedData = config["imageBytes"] as? FlutterStandardTypedData {
            return UIImage(data: typedData.data)
        }
        if let data = config["imageBytes"] as? Data {
            return UIImage(data: data)
        }
        if let path = config["imagePath"] as? String {
            let key = path as NSString
            if let cached = watermarkCache.object(forKey: key) {
                return cached
            }
            if let img = UIImage(contentsOfFile: path) {
                watermarkCache.setObject(img, forKey: key)
                return img
            }
        }
        return nil
    }

    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func cropSquare(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        let size = min(width, height)
        guard size > 0, (width != size || height != size) else { return image }
        let x = (width - size) / 2
        let y = (height - size) / 2
        let cropRect = CGRect(x: x, y: y, width: size, height: size)
        guard let cropped = cg.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: cropped, scale: 1.0, orientation: .up)
    }

    private static func resizeMaxSide(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let currentMax = max(image.size.width, image.size.height)
        guard currentMax > maxSide, maxSide > 0 else { return image }
        let scale = maxSide / currentMax
        let newSize = CGSize(width: round(image.size.width * scale), height: round(image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
