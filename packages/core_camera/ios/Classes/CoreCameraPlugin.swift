import Flutter
import UIKit
import AVFoundation
import Vision

public class CoreCameraPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    private var textureRegistry: FlutterTextureRegistry?
    private var textureId: Int64 = -1
    private var eventSink: FlutterEventSink?

    private let sessionQueue = DispatchQueue(label: "com.core.camera.session")
    private let analysisQueue = DispatchQueue(label: "com.core.camera.analysis")
    private let ioQueue = DispatchQueue(label: "com.core.camera.io")

    private var captureSession: AVCaptureSession?
    private var currentDevice: AVCaptureDevice?
    private var photoOutput: AVCapturePhotoOutput?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var latestPixelBuffer: CVPixelBuffer?
    private let pixelBufferLock = NSLock()
    private let stateLock = NSLock()

    private var pendingPhotoResult: FlutterResult?
    private var pendingPhotoOptions: [String: Any]?
    private var pendingPhotoLegacyMode: Bool = false

    private var currentAspectRatio: String = "4:3"
    private var currentFlashMode: String = "off"
    private var isFrontFacing: Bool = false
    private var isAnalysisPaused: Bool = false
    private var isPreviewPaused: Bool = false
    private var enableFaceAutoFocus: Bool = true
    private var enabledAnalyzers: Set<String> = []

    private let visionAnalyzers = VisionAnalyzers()

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = CoreCameraPlugin()
        instance.textureRegistry = registrar.textures()

        let methodChannel = FlutterMethodChannel(name: "com.core.camera/methods", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: methodChannel)

        let eventChannel = FlutterEventChannel(name: "com.core.camera/analysis_events", binaryMessenger: registrar.messenger())
        eventChannel.setStreamHandler(instance)
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        self.eventSink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        self.eventSink = nil
        return nil
    }

    public func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        pixelBufferLock.lock()
        defer { pixelBufferLock.unlock() }
        guard let buffer = latestPixelBuffer else { return nil }
        return Unmanaged.passRetained(buffer)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "checkPermission":
            handleCheckPermission(result: result)
        case "requestPermission":
            handleRequestPermission(result: result)
        case "openAppSettings":
            handleOpenAppSettings(result: result)
        case "detectFacesFromFile":
            handleDetectFacesFromFile(call: call, result: result)
        case "detectFacesFromBytes":
            handleDetectFacesFromBytes(call: call, result: result)
        case "availableCameras":
            handleAvailableCameras(result: result)

        case "initialize":
            guard let args = call.arguments as? [String: Any] else {
                result(FlutterError(code: "InvalidArgs", message: "Arguments missing", details: nil))
                return
            }
            let cameraName = args["cameraName"] as? String ?? ""
            let lensDirection = args["lensDirection"] as? String ?? "back"
            let aspectRatio = args["aspectRatio"] as? String ?? "4:3"
            let enableAutoFocus = args["enableFaceAutoFocus"] as? Bool ?? true
            var analyzersList = args["analyzers"] as? [String]
            if analyzersList == nil {
                let legacyMode = args["analyzerMode"] as? String ?? "faceDetection"
                analyzersList = (legacyMode == "none") ? [] : ["faceDetection"]
            }

            withStateLock {
                self.isFrontFacing = (lensDirection == "front")
                self.currentAspectRatio = aspectRatio
                self.enableFaceAutoFocus = enableAutoFocus
                self.enabledAnalyzers = Set(analyzersList ?? [])
                self.isAnalysisPaused = false
                self.isPreviewPaused = false
            }
            initializeCamera(cameraName: cameraName, aspectRatio: aspectRatio, result: result)

        case "getCapabilities":
            handleGetCapabilities(result: result)

        case "captureBurstFrame":
            let args = call.arguments as? [String: Any]
            let options = args?["options"] as? [String: Any]
            captureBurstFrame(options: options, result: result)

        case "captureHighResZsl":
            let args = call.arguments as? [String: Any]
            let options = args?["options"] as? [String: Any]
            captureHighResZsl(options: options, legacyMode: false, result: result)

        case "takePicture":
            captureHighResZsl(options: nil, legacyMode: true, result: result)

        case "pausePreview":
            sessionQueue.async { [weak self] in
                guard let self = self else {
                    DispatchQueue.main.async { result(nil) }
                    return
                }
                self.withStateLock {
                    self.isPreviewPaused = true
                    self.isAnalysisPaused = true
                }
                self.captureSession?.stopRunning()
                self.pixelBufferLock.lock()
                self.latestPixelBuffer = nil
                self.pixelBufferLock.unlock()
                DispatchQueue.main.async { result(nil) }
            }

        case "resumePreview":
            sessionQueue.async { [weak self] in
                guard let self = self else {
                    DispatchQueue.main.async { result(nil) }
                    return
                }
                self.withStateLock {
                    self.isPreviewPaused = false
                    self.isAnalysisPaused = false
                }
                if let session = self.captureSession, !session.isRunning {
                    session.startRunning()
                }
                DispatchQueue.main.async { result(nil) }
            }

        case "setFocusAndExposurePoint":
            if let args = call.arguments as? [String: Any],
               let x = args["x"] as? Double,
               let y = args["y"] as? Double {
                setFocusAndExposure(x: CGFloat(x), y: CGFloat(y))
            }
            result(nil)

        case "setFocusMode":
            if let args = call.arguments as? [String: Any],
               let mode = args["focusMode"] as? String {
                setFocusMode(mode)
            }
            result(nil)

        case "setExposureMode":
            if let args = call.arguments as? [String: Any],
               let mode = args["exposureMode"] as? String {
                setExposureMode(mode)
            }
            result(nil)

        case "setExposureOffset":
            if let args = call.arguments as? [String: Any],
               let offset = args["offset"] as? Double {
                setExposureOffset(Float(offset))
            }
            result(nil)

        case "setFlashMode":
            if let args = call.arguments as? [String: Any],
               let mode = args["flashMode"] as? String {
                setFlashMode(mode)
            }
            result(nil)

        case "setZoomLevel":
            if let args = call.arguments as? [String: Any],
               let zoom = args["zoom"] as? Double {
                sessionQueue.async { [weak self] in
                    guard let device = self?.currentDevice else { return }
                    do {
                        try device.lockForConfiguration()
                        let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 10.0)
                        device.videoZoomFactor = max(1.0, min(CGFloat(zoom), maxZoom))
                        device.unlockForConfiguration()
                    } catch {}
                }
            }
            result(nil)

        case "setAnalysisPaused":
            if let args = call.arguments as? [String: Any],
               let paused = args["paused"] as? Bool {
                withStateLock { self.isAnalysisPaused = paused }
            }
            result(nil)

        case "setAnalyzers":
            if let args = call.arguments as? [String: Any],
               let list = args["analyzers"] as? [String] {
                withStateLock { self.enabledAnalyzers = Set(list) }
            }
            result(nil)

        case "setAnalyzerMode":
            if let args = call.arguments as? [String: Any],
               let mode = args["analyzerMode"] as? String {
                withStateLock { self.isAnalysisPaused = (mode == "none") }
            }
            result(nil)

        case "dispose":
            disposeSession(result: result)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Permissions
    private func handleCheckPermission(result: @escaping FlutterResult) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            result("granted")
        case .denied, .restricted:
            result("permanentlyDenied")
        case .notDetermined:
            result("denied")
        @unknown default:
            result("denied")
        }
    }

    private func handleRequestPermission(result: @escaping FlutterResult) {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .authorized {
            result("granted")
            return
        }
        if status == .denied || status == .restricted {
            result("permanentlyDenied")
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                result(granted ? "granted" : "permanentlyDenied")
            }
        }
    }

    private func handleOpenAppSettings(result: @escaping FlutterResult) {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            result(false)
            return
        }
        DispatchQueue.main.async {
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:]) { success in
                    result(success)
                }
            } else {
                result(false)
            }
        }
    }

    // MARK: - Discovery & Capabilities
    private func handleAvailableCameras(result: @escaping FlutterResult) {
        var deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTelephotoCamera]
        if #available(iOS 13.0, *) {
            deviceTypes.append(.builtInUltraWideCamera)
        }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        let list: [[String: Any]] = discovery.devices.map { device in
            let dir: String
            switch device.position {
            case .front: dir = "front"
            case .back: dir = "back"
            default: dir = "external"
            }
            let lensType: String
            if #available(iOS 13.0, *), device.deviceType == .builtInUltraWideCamera {
                lensType = "ultraWide"
            } else if device.deviceType == .builtInTelephotoCamera {
                lensType = "telephoto"
            } else {
                lensType = "wide"
            }
            return [
                "name": device.uniqueID,
                "lensDirection": dir,
                "sensorOrientation": 90,
                "lensType": lensType
            ]
        }
        result(list)
    }

    private func handleGetCapabilities(result: @escaping FlutterResult) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else {
                DispatchQueue.main.async {
                    result([
                        "minZoom": 1.0,
                        "maxZoom": 1.0,
                        "minExposureOffset": 0.0,
                        "maxExposureOffset": 0.0,
                        "exposureStep": 0.1,
                        "hasFlash": false,
                        "hasTorch": false,
                        "isZslSupported": true,
                        "supportedAnalyzers": ["faceDetection", "barcodeScanning"]
                    ])
                }
                return
            }

            let maxZoom = min(Double(device.activeFormat.videoMaxZoomFactor), 10.0)
            let minExp = Double(device.minExposureTargetBias)
            let maxExp = Double(device.maxExposureTargetBias)
            let hasFlash = device.hasFlash
            let hasTorch = device.hasTorch

            DispatchQueue.main.async {
                result([
                    "minZoom": 1.0,
                    "maxZoom": maxZoom,
                    "minExposureOffset": minExp,
                    "maxExposureOffset": maxExp,
                    "exposureStep": 0.1,
                    "hasFlash": hasFlash,
                    "hasTorch": hasTorch,
                    "isZslSupported": true,
                    "supportedAnalyzers": ["faceDetection", "barcodeScanning"]
                ])
            }
        }
    }

    // MARK: - Initialize
    private func initializeCamera(cameraName: String, aspectRatio: String, result: @escaping FlutterResult) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.disposeSessionSync()

            let session = AVCaptureSession()
            if aspectRatio == "16:9" && session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            } else if session.canSetSessionPreset(.photo) {
                session.sessionPreset = .photo
            } else {
                session.sessionPreset = .high
            }

            let frontFacing = self.withStateLock { self.isFrontFacing }
            let device = AVCaptureDevice(uniqueID: cameraName) ?? AVCaptureDevice.default(
                .builtInWideAngleCamera,
                for: .video,
                position: frontFacing ? .front : .back
            )

            guard let captureDevice = device,
                  let input = try? AVCaptureDeviceInput(device: captureDevice),
                  session.canAddInput(input) else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "CameraInitError", message: "Unable to open camera input", details: nil))
                }
                return
            }

            session.beginConfiguration()
            session.addInput(input)
            self.currentDevice = captureDevice

            let videoOut = AVCaptureVideoDataOutput()
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.setSampleBufferDelegate(self, queue: self.analysisQueue)
            if session.canAddOutput(videoOut) {
                session.addOutput(videoOut)
                if let connection = videoOut.connection(with: .video) {
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = .portrait
                    }
                    if frontFacing && connection.isVideoMirroringSupported {
                        connection.isVideoMirrored = true
                    }
                }
            }
            self.videoOutput = videoOut

            let photoOut = AVCapturePhotoOutput()
            photoOut.isHighResolutionCaptureEnabled = true
            if #available(iOS 13.0, *) {
                photoOut.maxPhotoQualityPrioritization = .quality
            }
            if session.canAddOutput(photoOut) {
                session.addOutput(photoOut)
            }
            self.photoOutput = photoOut

            session.commitConfiguration()
            session.startRunning()
            self.captureSession = session

            let dims = CMVideoFormatDescriptionGetDimensions(captureDevice.activeFormat.formatDescription)
            let previewWidth = Double(max(dims.width, dims.height))
            let previewHeight = Double(min(dims.width, dims.height))

            DispatchQueue.main.async {
                var registeredId: Int64 = -1
                if let registry = self.textureRegistry {
                    registeredId = registry.register(self)
                }
                self.withStateLock {
                    self.textureId = registeredId
                }
                self.pixelBufferLock.lock()
                let hasBufferedFrame = self.latestPixelBuffer != nil
                self.pixelBufferLock.unlock()
                if registeredId >= 0 && hasBufferedFrame {
                    self.textureRegistry?.textureFrameAvailable(registeredId)
                }
                result([
                    "textureId": registeredId,
                    "previewWidth": previewWidth > 0 ? previewWidth : 1440.0,
                    "previewHeight": previewHeight > 0 ? previewHeight : 1080.0,
                    "sensorOrientation": 0,
                    "handlesCropAndRotation": true
                ])
            }
        }
    }

    // MARK: - Dual-Track Capture
    private func captureBurstFrame(options: [String: Any]?, result: @escaping FlutterResult) {
        let (paused, aspect) = withStateLock { (self.isPreviewPaused, self.currentAspectRatio) }
        if paused {
            result(FlutterError(code: "PreviewPaused", message: "Cannot capture burst frame while preview is paused", details: nil))
            return
        }

        pixelBufferLock.lock()
        let buffer = latestPixelBuffer
        pixelBufferLock.unlock()

        guard let pixelBuffer = buffer else {
            result(FlutterError(code: "NoFrameAvailable", message: "Preview frame buffer is not ready", details: nil))
            return
        }

        ioQueue.async {
            do {
                let processed = try NativeMediaProcessor.processPixelBuffer(
                    pixelBuffer,
                    aspectRatio: aspect,
                    options: options
                )
                DispatchQueue.main.async {
                    result(processed)
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(code: "BurstCaptureError", message: error.localizedDescription, details: nil))
                }
            }
        }
    }

    private func captureHighResZsl(options: [String: Any]?, legacyMode: Bool, result: @escaping FlutterResult) {
        sessionQueue.async { [weak self] in
            guard let self = self, let photoOut = self.photoOutput else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "NotInitialized", message: "PhotoOutput not ready", details: nil))
                }
                return
            }

            let flashMode: String? = self.withStateLock {
                if self.pendingPhotoResult != nil {
                    return nil
                }
                self.pendingPhotoResult = result
                self.pendingPhotoOptions = options
                self.pendingPhotoLegacyMode = legacyMode
                return self.currentFlashMode
            }
            guard let activeFlashMode = flashMode else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "PreviousCapturePending", message: "A capture is already in progress", details: nil))
                }
                return
            }

            let settings = AVCapturePhotoSettings()
            settings.isHighResolutionPhotoEnabled = true
            if #available(iOS 13.0, *) {
                settings.photoQualityPrioritization = .balanced
            }
            if let device = self.currentDevice, device.hasFlash {
                switch activeFlashMode {
                case "auto": settings.flashMode = .auto
                case "always": settings.flashMode = .on
                default: settings.flashMode = .off
                }
            }
            if let connection = photoOut.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
            photoOut.capturePhoto(with: settings, delegate: self)
        }
    }

    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let capturedState: (FlutterResult?, [String: Any]?, Bool, String) = withStateLock {
            let cb = self.pendingPhotoResult
            let opts = self.pendingPhotoOptions
            let legacy = self.pendingPhotoLegacyMode
            let aspect = self.currentAspectRatio
            self.pendingPhotoResult = nil
            self.pendingPhotoOptions = nil
            self.pendingPhotoLegacyMode = false
            return (cb, opts, legacy, aspect)
        }
        guard let callback = capturedState.0 else { return }
        let options = capturedState.1
        let legacyMode = capturedState.2
        let aspect = capturedState.3

        if let error = error {
            DispatchQueue.main.async {
                callback(FlutterError(code: "CaptureError", message: error.localizedDescription, details: nil))
            }
            return
        }

        guard let data = photo.fileDataRepresentation() else {
            DispatchQueue.main.async {
                callback(FlutterError(code: "CaptureError", message: "Empty photo data", details: nil))
            }
            return
        }

        ioQueue.async {
            if legacyMode {
                let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("CAP_\(UUID().uuidString).jpg")
                do {
                    try data.write(to: tempUrl)
                    DispatchQueue.main.async { callback(tempUrl.path) }
                } catch {
                    DispatchQueue.main.async {
                        callback(FlutterError(code: "FileError", message: error.localizedDescription, details: nil))
                    }
                }
                return
            }

            do {
                let processed = try NativeMediaProcessor.processPhotoData(
                    data,
                    aspectRatio: aspect,
                    options: options
                )
                DispatchQueue.main.async { callback(processed) }
            } catch {
                DispatchQueue.main.async {
                    callback(FlutterError(code: "ProcessError", message: error.localizedDescription, details: nil))
                }
            }
        }
    }

    // MARK: - Video Frame Output & Vision Analysis
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let (paused, analysisPaused, analyzers, currentTexId) = withStateLock {
            (self.isPreviewPaused, self.isAnalysisPaused, self.enabledAnalyzers, self.textureId)
        }
        if paused { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        pixelBufferLock.lock()
        latestPixelBuffer = pixelBuffer
        pixelBufferLock.unlock()

        if currentTexId >= 0 {
            textureRegistry?.textureFrameAvailable(currentTexId)
        }

        if analysisPaused || analyzers.isEmpty { return }

        visionAnalyzers.analyze(pixelBuffer: pixelBuffer, enabledAnalyzers: analyzers) { [weak self] payload in
            DispatchQueue.main.async {
                self?.eventSink?(payload)
            }
        }
    }

    // MARK: - Controls
    private func setFocusAndExposure(x: CGFloat, y: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            let frontFacing = self.withStateLock { self.isFrontFacing }
            do {
                try device.lockForConfiguration()
                let point = frontFacing ? CGPoint(x: y, y: x) : CGPoint(x: y, y: 1.0 - x)
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func setFocusMode(_ mode: String) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if mode == "locked", device.isFocusModeSupported(.locked) {
                    device.focusMode = .locked
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func setExposureMode(_ mode: String) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if mode == "locked", device.isExposureModeSupported(.locked) {
                    device.exposureMode = .locked
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func setExposureOffset(_ offset: Float) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            let clamped = max(device.minExposureTargetBias, min(device.maxExposureTargetBias, offset))
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func setFlashMode(_ mode: String) {
        withStateLock {
            self.currentFlashMode = mode
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                if mode == "torch" && device.isTorchModeSupported(.on) {
                    try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                } else if device.isTorchModeSupported(.off) {
                    device.torchMode = .off
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    // MARK: - Dispose
    private func disposeSession(result: @escaping FlutterResult) {
        sessionQueue.async { [weak self] in
            self?.disposeSessionSync()
            DispatchQueue.main.async {
                result(nil)
            }
        }
    }

    private func disposeSessionSync() {
        let (pendingCallback, oldTextureId) = withStateLock { () -> (FlutterResult?, Int64) in
            let cb = self.pendingPhotoResult
            self.pendingPhotoResult = nil
            self.pendingPhotoOptions = nil
            self.pendingPhotoLegacyMode = false
            let id = self.textureId
            self.textureId = -1
            return (cb, id)
        }
        if let callback = pendingCallback {
            DispatchQueue.main.async {
                callback(FlutterError(code: "Disposed", message: "Camera session disposed during capture", details: nil))
            }
        }

        captureSession?.stopRunning()
        captureSession = nil
        currentDevice = nil
        photoOutput = nil
        videoOutput = nil
        pixelBufferLock.lock()
        latestPixelBuffer = nil
        pixelBufferLock.unlock()
        if oldTextureId >= 0 {
            DispatchQueue.main.async { [weak self] in
                self?.textureRegistry?.unregisterTexture(oldTextureId)
            }
        }
    }

    // MARK: - Static Face Detection
    private func handleDetectFacesFromFile(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let filePath = args["filePath"] as? String else {
            result(FlutterError(code: "InvalidArgs", message: "filePath is required", details: nil))
            return
        }
        analysisQueue.async { [weak self] in
            guard let self = self else { return }
            guard let image = UIImage(contentsOfFile: filePath), let cgImage = image.cgImage else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "FileNotFound", message: "Failed to read image at: \(filePath)", details: nil))
                }
                return
            }
            self.runFaceDetectionOnAnalysisQueue(
                cgImage: cgImage,
                orientation: self.cgImageOrientation(from: image.imageOrientation),
                result: result
            )
        }
    }

    private func handleDetectFacesFromBytes(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let typedData = args["bytes"] as? FlutterStandardTypedData else {
            result(FlutterError(code: "InvalidArgs", message: "bytes data is required", details: nil))
            return
        }
        let data = typedData.data
        analysisQueue.async { [weak self] in
            guard let self = self else { return }
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "DecodeFailed", message: "Failed to decode UIImage from bytes", details: nil))
                }
                return
            }
            self.runFaceDetectionOnAnalysisQueue(
                cgImage: cgImage,
                orientation: self.cgImageOrientation(from: image.imageOrientation),
                result: result
            )
        }
    }

    private func runFaceDetectionOnAnalysisQueue(cgImage: CGImage, orientation: CGImagePropertyOrientation, result: @escaping FlutterResult) {
        // VNImageRequestHandler applies `orientation` before running Vision, so
        // VNFaceObservation coordinates are in the oriented (upright) pixel space.
        let isSwappedOrientation = orientation == .left ||
            orientation == .right ||
            orientation == .leftMirrored ||
            orientation == .rightMirrored
        let width = isSwappedOrientation ? CGFloat(cgImage.height) : CGFloat(cgImage.width)
        let height = isSwappedOrientation ? CGFloat(cgImage.width) : CGFloat(cgImage.height)

        var replied = false
        let replyOnce: (Any?) -> Void = { value in
            if replied { return }
            replied = true
            DispatchQueue.main.async {
                result(value)
            }
        }

            let request = VNDetectFaceLandmarksRequest { req, err in
                if let err = err {
                    replyOnce(FlutterError(code: "AnalysisFailed", message: err.localizedDescription, details: nil))
                    return
                }

                guard let observations = req.results as? [VNFaceObservation] else {
                    replyOnce([])
                    return
                }

                var serializedFaces: [[String: Any]] = []
                for obs in observations {
                    if obs.confidence < 0.65 { continue }
                    let box = obs.boundingBox
                    let left = box.origin.x * width
                    let bottom = (1.0 - box.origin.y) * height
                    let right = (box.origin.x + box.size.width) * width
                    let top = (1.0 - (box.origin.y + box.size.height)) * height

                    let yawDeg = -(obs.yaw?.doubleValue ?? 0.0) * (180.0 / .pi)
                    var pitchDeg = 0.0
                    if #available(iOS 15.0, *) {
                        pitchDeg = (obs.pitch?.doubleValue ?? 0.0) * (180.0 / .pi)
                    }
                    let rollDeg = -(obs.roll?.doubleValue ?? 0.0) * (180.0 / .pi)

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
                        let leftPoints = leftEye.normalizedPoints
                        let rightPoints = rightEye.normalizedPoints
                        let leftAvgY = leftPoints.map { $0.y }.reduce(0, +) / CGFloat(leftPoints.count)
                        let leftAvgX = leftPoints.map { $0.x }.reduce(0, +) / CGFloat(leftPoints.count)
                        let rightAvgY = rightPoints.map { $0.y }.reduce(0, +) / CGFloat(rightPoints.count)
                        let rightAvgX = rightPoints.map { $0.x }.reduce(0, +) / CGFloat(rightPoints.count)

                        let leftPixelX = (box.origin.x + leftAvgX * box.size.width) * width
                        let leftPixelY = (1.0 - (box.origin.y + leftAvgY * box.size.height)) * height
                        let rightPixelX = (box.origin.x + rightAvgX * box.size.width) * width
                        let rightPixelY = (1.0 - (box.origin.y + rightAvgY * box.size.height)) * height

                        faceMap["eyeY"] = (leftPixelY + rightPixelY) / 2.0
                        faceMap["leftEyeX"] = leftPixelX
                        faceMap["leftEyeY"] = leftPixelY
                        faceMap["rightEyeX"] = rightPixelX
                        faceMap["rightEyeY"] = rightPixelY
                    }

                    if let landmarks = obs.landmarks,
                       let contour = landmarks.faceContour,
                       !contour.normalizedPoints.isEmpty {
                        var minNormY: CGFloat = 1.0
                        for pt in contour.normalizedPoints {
                            if pt.y < minNormY {
                                minNormY = pt.y
                            }
                        }
                        let chinPixelY = (1.0 - (box.origin.y + minNormY * box.size.height)) * height
                        faceMap["chinY"] = chinPixelY
                    }

                    if let mouthOpenRatio = VisionAnalyzers.computeMouthOpenRatio(for: obs) {
                        faceMap["mouthOpenRatio"] = mouthOpenRatio
                    }

                    serializedFaces.append(faceMap)
                }

                replyOnce(serializedFaces)
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                replyOnce(FlutterError(code: "HandlerError", message: error.localizedDescription, details: nil))
            }
    }

    private func cgImageOrientation(from imageOrientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch imageOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
