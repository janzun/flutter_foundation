import Foundation
import Vision
import CoreVideo

/// iOS 系统原生 Vision 零拷贝分析器（0 字节包体增量）
final class VisionAnalyzers {
    private var lastFaceAnalyzeTime: TimeInterval = 0
    private var lastBarcodeAnalyzeTime: TimeInterval = 0
    private var isProcessingFace = false
    private var isProcessingBarcode = false

    func analyze(
        pixelBuffer: CVPixelBuffer,
        enabledAnalyzers: Set<String>,
        onResult: @escaping ([String: Any]) -> Void
    ) {
        let now = CACurrentMediaTime()
        let width = Double(CVPixelBufferGetWidth(pixelBuffer))
        let height = Double(CVPixelBufferGetHeight(pixelBuffer))

        if enabledAnalyzers.contains("faceDetection"),
           !isProcessingFace,
           (now - lastFaceAnalyzeTime) >= 0.14 {
            isProcessingFace = true
            lastFaceAnalyzeTime = now
            performFaceAnalysis(pixelBuffer: pixelBuffer, width: width, height: height, onResult: onResult)
        }

        if enabledAnalyzers.contains("barcodeScanning"),
           !isProcessingBarcode,
           (now - lastBarcodeAnalyzeTime) >= 0.10 {
            isProcessingBarcode = true
            lastBarcodeAnalyzeTime = now
            performBarcodeAnalysis(pixelBuffer: pixelBuffer, width: width, height: height, onResult: onResult)
        }
    }

    private func performFaceAnalysis(
        pixelBuffer: CVPixelBuffer,
        width: Double,
        height: Double,
        onResult: @escaping ([String: Any]) -> Void
    ) {
        defer { isProcessingFace = false }

        let request = VNDetectFaceLandmarksRequest { req, _ in
            let observations = (req.results as? [VNFaceObservation]) ?? []
            var serializedFaces: [[String: Any]] = []

            for obs in observations {
                if obs.confidence < 0.65 { continue }
                let box = obs.boundingBox
                let left = box.minX * width
                let top = (1.0 - box.maxY) * height
                let right = box.maxX * width
                let bottom = (1.0 - box.minY) * height

                let yawDeg = -(obs.yaw?.doubleValue ?? 0.0) * 180.0 / Double.pi
                let rollDeg = -(obs.roll?.doubleValue ?? 0.0) * 180.0 / Double.pi
                var pitchDeg = 0.0
                if #available(iOS 15.0, *) {
                    pitchDeg = (obs.pitch?.doubleValue ?? 0.0) * 180.0 / Double.pi
                }

                var faceMap: [String: Any] = [
                    "left": left,
                    "top": top,
                    "right": right,
                    "bottom": bottom,
                    "headEulerAngleX": pitchDeg,
                    "headEulerAngleY": yawDeg,
                    "headEulerAngleZ": rollDeg
                ]

                if let landmarks = obs.landmarks,
                   let leftEye = landmarks.leftEye,
                   let rightEye = landmarks.rightEye,
                   !leftEye.normalizedPoints.isEmpty,
                   !rightEye.normalizedPoints.isEmpty {
                    let lPts = leftEye.normalizedPoints
                    let rPts = rightEye.normalizedPoints
                    let lAvgX = lPts.map { $0.x }.reduce(0, +) / CGFloat(lPts.count)
                    let lAvgY = lPts.map { $0.y }.reduce(0, +) / CGFloat(lPts.count)
                    let rAvgX = rPts.map { $0.x }.reduce(0, +) / CGFloat(rPts.count)
                    let rAvgY = rPts.map { $0.y }.reduce(0, +) / CGFloat(rPts.count)

                    let lPixelX = (box.origin.x + lAvgX * box.size.width) * width
                    let lPixelY = (1.0 - (box.origin.y + lAvgY * box.size.height)) * height
                    let rPixelX = (box.origin.x + rAvgX * box.size.width) * width
                    let rPixelY = (1.0 - (box.origin.y + rAvgY * box.size.height)) * height

                    faceMap["eyeY"] = (lPixelY + rPixelY) / 2.0
                    faceMap["leftEyeX"] = lPixelX
                    faceMap["leftEyeY"] = lPixelY
                    faceMap["rightEyeX"] = rPixelX
                    faceMap["rightEyeY"] = rPixelY
                }

                if let contour = obs.landmarks?.faceContour, !contour.normalizedPoints.isEmpty {
                    var minNormY: CGFloat = 1.0
                    for pt in contour.normalizedPoints where pt.y < minNormY {
                        minNormY = pt.y
                    }
                    faceMap["chinY"] = (1.0 - (box.origin.y + minNormY * box.size.height)) * height
                }

                serializedFaces.append(faceMap)
            }

            onResult([
                "type": "face",
                "frameWidth": width,
                "frameHeight": height,
                "isAmbientDark": false,
                "ambientLuminance": 128.0,
                "faces": serializedFaces
            ])
        }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([request])
    }

    private func performBarcodeAnalysis(
        pixelBuffer: CVPixelBuffer,
        width: Double,
        height: Double,
        onResult: @escaping ([String: Any]) -> Void
    ) {
        defer { isProcessingBarcode = false }

        let request = VNDetectBarcodesRequest { req, _ in
            let observations = (req.results as? [VNBarcodeObservation]) ?? []
            var serialized: [[String: Any]] = []

            for obs in observations {
                guard let rawValue = obs.payloadStringValue, !rawValue.isEmpty else { continue }
                let box = obs.boundingBox
                let left = box.minX * width
                let top = (1.0 - box.maxY) * height
                let right = box.maxX * width
                let bottom = (1.0 - box.minY) * height

                let corners: [[String: Double]] = [
                    ["x": obs.topLeft.x * width, "y": (1.0 - obs.topLeft.y) * height],
                    ["x": obs.topRight.x * width, "y": (1.0 - obs.topRight.y) * height],
                    ["x": obs.bottomRight.x * width, "y": (1.0 - obs.bottomRight.y) * height],
                    ["x": obs.bottomLeft.x * width, "y": (1.0 - obs.bottomLeft.y) * height]
                ]

                serialized.append([
                    "rawValue": rawValue,
                    "displayValue": rawValue,
                    "format": Self.mapSymbology(obs.symbology),
                    "left": left,
                    "top": top,
                    "right": right,
                    "bottom": bottom,
                    "corners": corners
                ])
            }

            onResult([
                "type": "barcode",
                "frameWidth": width,
                "frameHeight": height,
                "timestampMs": Int(Date().timeIntervalSince1970 * 1000),
                "barcodes": serialized
            ])
        }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([request])
    }

    private static func mapSymbology(_ symbology: VNBarcodeSymbology) -> String {
        switch symbology {
        case .qr: return "qr"
        case .ean13: return "ean13"
        case .ean8: return "ean8"
        case .code128: return "code128"
        case .code39: return "code39"
        case .upce: return "upce"
        case .dataMatrix: return "dataMatrix"
        case .pdf417: return "pdf417"
        case .aztec: return "aztec"
        default: return "unknown"
        }
    }
}
