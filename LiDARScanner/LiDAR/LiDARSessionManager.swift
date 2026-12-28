import ARKit
import AVFoundation
import Combine
import UIKit

final class LiDARSessionManager: NSObject, ObservableObject, ARSessionDelegate {
    @Published private(set) var frame: ProcessedDepthFrame?
    @Published private(set) var status = "正在啟動 LiDAR……"
    @Published private(set) var cameraPermissionDenied = false
    let session = ARSession()
    private static let processor = DepthFrameProcessor()
    private static let processingQueue = DispatchQueue(label: "lidar.depth.processing", qos: .userInitiated)
    private var isRunning = false

    override init() { super.init(); session.delegate = self }

    func start() {
        guard !isRunning else { return }
        guard ARWorldTrackingConfiguration.isSupported else { status = "此裝置不支援 ARKit"; return }
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else { status = "此裝置不支援 LiDAR 深度掃描"; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: runSession()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in Task { @MainActor in granted ? self?.runSession() : self?.denyCamera() } }
        default: denyCamera()
        }
    }

    func pause() { guard isRunning else { return }; session.pause(); isRunning = false }
    private func denyCamera() { cameraPermissionDenied = true; status = "需要相機權限才能取得 LiDAR 深度資料" }
    private func runSession() { let configuration = ARWorldTrackingConfiguration(); configuration.frameSemantics = ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) ? [.sceneDepth, .smoothedSceneDepth] : [.sceneDepth]; session.run(configuration, options: [.resetTracking, .removeExistingAnchors]); isRunning = true; status = "正在取得 LiDAR 資料……" }
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let depth = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        Self.processingQueue.async { [weak self] in
            let output = Self.processor.process(frame: frame, depth: depth)
            Task { @MainActor in self?.frame = output; self?.status = "" }
        }
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) { Task { @MainActor in self.status = "LiDAR session 發生錯誤：\(error.localizedDescription)"; self.isRunning = false } }
    nonisolated func sessionWasInterrupted(_ session: ARSession) { Task { @MainActor in self.status = "相機 session 已中斷" } }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) { Task { @MainActor in self.runSession() } }
}
