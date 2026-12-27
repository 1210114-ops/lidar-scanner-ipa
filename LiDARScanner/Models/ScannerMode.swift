import Foundation

enum ScannerMode: String, CaseIterable, Identifiable {
    case depth = "深度"
    case pointCloud = "點雲"
    case grid = "網格"
    case distance = "測距"
    var id: String { rawValue }
}

struct DepthMetrics {
    var center: Float?
    var nearest: Float?
    var farthest: Float?
    var validRatio: Double?
    var highConfidenceRatio: Double?
}

struct CloudPoint: Identifiable {
    let id: Int
    let x: Float
    let y: Float
    let z: Float
    let depth: Float
}

struct GridSegment: Identifiable {
    let id: Int
    let a: CloudPoint
    let b: CloudPoint
}

struct MeasurementPoint {
    let position: SIMD3<Float>
    let depth: Float
}
