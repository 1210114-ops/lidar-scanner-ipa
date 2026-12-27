import ARKit
import CoreImage
import CoreVideo
import Foundation
import UIKit

enum ScanConstants {
    static let minimumDepth: Float = 0.2
    static let maximumDepth: Float = 5.0
    static let pointStride = 4
    static let gridStride = 8
}

struct ProcessedDepthFrame {
    let image: CGImage?
    let metrics: DepthMetrics
    let points: [CloudPoint]
    let grid: [GridSegment]
    let depthSize: CGSize
    let cameraTransform: simd_float4x4
}

final class DepthFrameProcessor {
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    func process(frame: ARFrame, depth: ARDepthData) -> ProcessedDepthFrame {
        let depthMap = depth.depthMap
        let confidenceMap = depth.confidenceMap
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        var values = Array(repeating: Float.nan, count: width * height)
        var confidences = Array(repeating: UInt8(0), count: width * height)

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        let depthStride = CVPixelBufferGetBytesPerRow(depthMap) / MemoryLayout<Float32>.size
        if let base = CVPixelBufferGetBaseAddress(depthMap)?.assumingMemoryBound(to: Float32.self) {
            for y in 0..<height {
                for x in 0..<width { values[y * width + x] = base[y * depthStride + x] }
            }
        }
        if let map = confidenceMap {
            CVPixelBufferLockBaseAddress(map, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            let cw = CVPixelBufferGetWidth(map), ch = CVPixelBufferGetHeight(map)
            let stride = CVPixelBufferGetBytesPerRow(map)
            if let base = CVPixelBufferGetBaseAddress(map)?.assumingMemoryBound(to: UInt8.self) {
                for y in 0..<height {
                    let sy = min(ch - 1, y * ch / max(height, 1))
                    for x in 0..<width {
                        let sx = min(cw - 1, x * cw / max(width, 1))
                        confidences[y * width + x] = base[sy * stride + sx]
                    }
                }
            }
        }

        let valid = values.enumerated().filter { $0.element.isFinite && $0.element >= ScanConstants.minimumDepth && $0.element <= ScanConstants.maximumDepth }
        let validValues = valid.map(\.element)
        let centerValues = centerWindow(values, width: width, height: height)
        let sortedCenter = centerValues.filter { $0.isFinite && $0 >= ScanConstants.minimumDepth && $0 <= ScanConstants.maximumDepth }.sorted()
        let center = sortedCenter.isEmpty ? nil : sortedCenter[sortedCenter.count / 2]
        let high = valid.filter { confidences[$0.offset] >= UInt8(ARConfidenceLevel.high.rawValue) }.count
        let metrics = DepthMetrics(center: center, nearest: validValues.min(), farthest: validValues.max(), validRatio: values.isEmpty ? nil : Double(valid.count) / Double(values.count), highConfidenceRatio: valid.isEmpty || confidenceMap == nil ? nil : Double(high) / Double(valid.count))
        let points = makePoints(values: values, confidences: confidences, width: width, height: height, frame: frame)
        let grid = makeGrid(points: points, width: width / ScanConstants.gridStride)
        return ProcessedDepthFrame(image: makeImage(values: values, width: width, height: height), metrics: metrics, points: points, grid: grid, depthSize: CGSize(width: width, height: height), cameraTransform: frame.camera.transform)
    }

    private func centerWindow(_ values: [Float], width: Int, height: Int) -> [Float] {
        guard width > 0, height > 0 else { return [] }
        let cx = width / 2, cy = height / 2
        return (-4...4).flatMap { dy in (-4...4).map { dx in values[max(0, min(height - 1, cy + dy)) * width + max(0, min(width - 1, cx + dx))] } }
    }

    private func makePoints(values: [Float], confidences: [UInt8], width: Int, height: Int, frame: ARFrame) -> [CloudPoint] {
        let camera = frame.camera, imageSize = CGSize(width: CVPixelBufferGetWidth(frame.capturedImage), height: CVPixelBufferGetHeight(frame.capturedImage))
        let sx = imageSize.width / CGFloat(width), sy = imageSize.height / CGFloat(height)
        let fx = camera.intrinsics[0, 0] / Float(sx), fy = camera.intrinsics[1, 1] / Float(sy), cx = camera.intrinsics[2, 0] / Float(sx), cy = camera.intrinsics[2, 1] / Float(sy)
        var result: [CloudPoint] = []; result.reserveCapacity(width * height / (ScanConstants.pointStride * ScanConstants.pointStride))
        for y in stride(from: 0, to: height, by: ScanConstants.pointStride) {
            for x in stride(from: 0, to: width, by: ScanConstants.pointStride) {
                let z = values[y * width + x]
                guard z.isFinite, z >= ScanConstants.minimumDepth, z <= ScanConstants.maximumDepth, confidences[y * width + x] >= UInt8(ARConfidenceLevel.high.rawValue) else { continue }
                // ARKit 相機座標的前方是 -Z；影像 y 向下，因此反投影時 y 取負號。
                let px = (Float(x) - cx) * z / fx, py = -(Float(y) - cy) * z / fy
                result.append(CloudPoint(id: result.count, x: px, y: py, z: -z, depth: z))
            }
        }
        return result
    }

    private func makeGrid(points: [CloudPoint], width: Int) -> [GridSegment] {
        guard width > 1 else { return [] }
        var result: [GridSegment] = []
        for index in points.indices {
            let right = index + 1, down = index + width
            if right < points.count, abs(points[index].depth - points[right].depth) < max(0.08, points[index].depth * 0.08) { result.append(GridSegment(id: result.count, a: points[index], b: points[right])) }
            if down < points.count, abs(points[index].depth - points[down].depth) < max(0.08, points[index].depth * 0.08) { result.append(GridSegment(id: result.count, a: points[index], b: points[down])) }
        }
        return result
    }

    private func makeImage(values: [Float], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        var rgba = Array(repeating: UInt8(0), count: width * height * 4)
        for i in values.indices {
            let z = values[i]
            guard z.isFinite, z >= ScanConstants.minimumDepth, z <= ScanConstants.maximumDepth else { continue }
            let t = CGFloat((z - ScanConstants.minimumDepth) / (ScanConstants.maximumDepth - ScanConstants.minimumDepth))
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor(hue: (1.0 - t) * 0.66, saturation: 0.95, brightness: 0.95, alpha: 1).getRed(&red, green: &green, blue: &blue, alpha: nil)
            rgba[i * 4] = UInt8(red * 255); rgba[i * 4 + 1] = UInt8(green * 255); rgba[i * 4 + 2] = UInt8(blue * 255); rgba[i * 4 + 3] = 255
        }
        let cs = CGColorSpaceCreateDeviceRGB(), provider = CGDataProvider(data: Data(rgba) as CFData)
        return provider.flatMap { CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
    }
}
