// PoseEngine.swift
//
// Captures webcam frames with AVFoundation, runs Apple's Vision body-pose
// detector on each frame, feeds the keypoints to ExerciseClassifier, and
// publishes everything for SwiftUI to render.

import AVFoundation
import Vision
import CoreImage
import SwiftUI
import Combine
import simd

final class PoseEngine: NSObject, ObservableObject {
    @Published var frame: CGImage?                 // latest frame for preview
    @Published var points: [Joint: CGPoint] = [:]  // normalised (y up) for the skeleton overlay
    @Published var result = Classification()
    @Published var fps: Double = 0
    @Published var frameAspect: CGFloat = 16.0 / 9.0
    @Published var status: Status = .starting

    enum Status: Equatable { case starting, denied, noCamera, running }

    // touched only on `queue`
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "pose.camera.queue")
    private let request = VNDetectHumanBodyPoseRequest()          // 2-D: overlay, visibility, orientation
    private let request3D = VNDetectHumanBodyPose3DRequest()      // 3-D: true joint angles
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let classifier = ExerciseClassifier()
    private var lastFrameTime = CFAbsoluteTimeGetCurrent()

    private static let jointMap: [VNHumanBodyPoseObservation.JointName: Joint] = [
        .nose: .nose,
        .leftShoulder: .lSh, .rightShoulder: .rSh,
        .leftElbow: .lEl, .rightElbow: .rEl,
        .leftWrist: .lWr, .rightWrist: .rWr,
        .leftHip: .lHip, .rightHip: .rHip,
        .leftKnee: .lKn, .rightKnee: .rKn,
        .leftAnkle: .lAn, .rightAnkle: .rAn,
    ]
    private static let jointMap3D: [VNHumanBodyPose3DObservation.JointName: Joint] = [
        .leftShoulder: .lSh, .rightShoulder: .rSh,
        .leftElbow: .lEl, .rightElbow: .rEl,
        .leftWrist: .lWr, .rightWrist: .rWr,
        .leftHip: .lHip, .rightHip: .rHip,
        .leftKnee: .lKn, .rightKnee: .rKn,
        .leftAnkle: .lAn, .rightAnkle: .rAn,
    ]

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async { ok ? self?.configureAndRun() : (self?.status = .denied) }
            }
        default:
            status = .denied
        }
    }

    func stop() { queue.async { [weak self] in self?.session.stopRunning() } }

    private func setStatus(_ s: Status) { DispatchQueue.main.async { self.status = s } }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .hd1280x720
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video)
            guard let device, let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.setStatus(.noCamera); return
            }
            self.session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.queue)
            if self.session.canAddOutput(output) { self.session.addOutput(output) }
            self.session.commitConfiguration()
            self.session.startRunning()
            self.setStatus(.running)
        }
    }
}

extension PoseEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let aspect = h == 0 ? 1.777 : Double(w) / Double(h)

        // frame image for preview
        let ci = CIImage(cvPixelBuffer: pb)
        let cg = ciContext.createCGImage(ci, from: ci.extent)

        // run Vision body-pose (2-D + 3-D in a single pass over the frame)
        var pose: [Joint: P] = [:]
        var draw: [Joint: CGPoint] = [:]
        var pose3D: [Joint: V3] = [:]
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        try? handler.perform([request, request3D])

        if let obs = request.results?.first,
           let pts = try? obs.recognizedPoints(.all) {
            for (vKey, joint) in PoseEngine.jointMap {
                if let rp = pts[vKey], rp.confidence > 0.1 {
                    pose[joint] = P(x: Double(rp.location.x), y: Double(rp.location.y), c: Double(rp.confidence))
                    draw[joint] = rp.location          // normalised, y up
                }
            }
        }
        if let obs3 = request3D.results?.first {
            for (vKey, joint) in PoseEngine.jointMap3D {
                if let rp = try? obs3.recognizedPoint(vKey) {
                    let t = rp.position.columns.3       // translation = 3-D position (metres)
                    pose3D[joint] = V3(x: Double(t.x), y: Double(t.y), z: Double(t.z))
                }
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        let dt = now - lastFrameTime
        lastFrameTime = now
        let instFps = dt > 0 ? 1.0 / dt : 0

        let classification = classifier.update(pose, pose3D, aspect: aspect, now: now)

        DispatchQueue.main.async {
            if let cg { self.frame = cg }
            self.frameAspect = CGFloat(aspect)
            self.points = draw
            self.result = classification
            self.fps = 0.9 * self.fps + 0.1 * instFps
        }
    }
}
