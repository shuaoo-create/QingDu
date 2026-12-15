import Foundation
import AVFoundation
import CoreMedia
import Vision

/// Capture and Vision share one serial queue. Late frames are dropped by AVFoundation.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Event {
        case started
        case presence(Int, Double)
        case sample(Capture, Double)
        case fault(String)
    }
    private let queue = DispatchQueue(label: "local.qingdu.capture", qos: .userInitiated)
    private let reader = FaceReader()
    private var active: AVCaptureSession?
    private var stream: AVCaptureVideoDataOutput?
    private var observers = [NSObjectProtocol]()
    private var singleFrameCount = 0
    private var tracking = false
    private var lastRead = -Double.infinity
    private var receive: ((Event) -> Void)?

    func start(_ sink: @escaping (Event) -> Void) {
        queue.async {
            self.releaseSession()
            self.receive = sink
            self.configure()
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        queue.async {
            self.releaseSession()
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }

    private func releaseSession() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        receive = nil
        stream?.setSampleBufferDelegate(nil, queue: nil)
        if let session = active, session.isRunning { session.stopRunning() }
        singleFrameCount = 0
        tracking = false
        active = nil
        stream = nil
        lastRead = -Double.infinity
    }

    private func configure() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            receive?(.fault("请允许晴度访问相机"))
            return
        }
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified
        ).devices
        guard let camera = devices.first(where: {
            $0.deviceType == .builtInWideAngleCamera && !$0.isContinuityCamera && $0.isConnected
        }) else {
            receive?(.fault("没有找到内置相机，请打开屏幕再试"))
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: camera)
            let session = AVCaptureSession()
            let output = AVCaptureVideoDataOutput()
            session.beginConfiguration()
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                receive?(.fault("内置相机暂时不可用"))
                return
            }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            else if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            else if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                receive?(.fault("无法读取相机画面"))
                return
            }
            output.alwaysDiscardsLateVideoFrames = true
            if output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)
            session.commitConfiguration()
            active = session
            stream = output
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                let t = NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                    [weak self, weak session] _ in
                    self?.queue.async { [weak self, weak session] in
                        guard let self, let session, self.active === session else { return }
                        self.receive?(.fault("相机连接中断，请重新开始"))
                    }
                }
                observers.append(t)
            }
            session.startRunning()
            receive?(session.isRunning ? .started : .fault("相机启动失败，请稍后重试"))
        } catch {
            receive?(.fault("内置相机不可用，请检查相机权限"))
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard output === stream, now - lastRead >= 0.15, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        lastRead = now
        autoreleasepool {
            if !tracking {
                let request = VNDetectFaceRectanglesRequest()
                do {
                    try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
                    let count = request.results?.count ?? 0
                    singleFrameCount = count == 1 ? singleFrameCount + 1 : 0
                    tracking = singleFrameCount >= 2
                    receive?(.presence(count, now))
                } catch {
                    receive?(.fault("无法检测人脸，请重试"))
                }
                return
            }
            let result = reader.read(buffer)
            switch result {
            case .unavailable(.absent), .unavailable(.multiple):
                tracking = false
                singleFrameCount = 0
            default: break
            }
            receive?(.sample(result, now))
        }
    }
}
