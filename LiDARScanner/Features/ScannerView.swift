import SwiftUI

struct ScannerView: View {
    @ObservedObject var session: LiDARSessionManager
    @State private var mode: ScannerMode = .depth
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1

    var body: some View {
        ZStack { Color.black.ignoresSafeArea(); VStack(spacing: 12) {
            ModeSelector(mode: $mode)
            visualization
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            MetricCard(mode: mode, frame: session.frame, status: session.status)
        }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8) }
        .task { session.start() }
        .onDisappear { session.pause() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in session.pause() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in session.start() }
    }

    @ViewBuilder private var visualization: some View {
        if let frame = session.frame {
            switch mode {
            case .depth, .distance: DepthImageView(frame: frame.image, zoom: zoom)
            case .pointCloud: PointCloudView(points: frame.points, zoom: zoom)
            case .grid: GridView(segments: frame.grid, zoom: zoom)
            }
        } else { ProgressView(session.status.isEmpty ? "正在取得深度資料……" : session.status).tint(.white).foregroundStyle(.white) }
    }
}

struct ModeSelector: View { @Binding var mode: ScannerMode; var body: some View { HStack(spacing: 4) { ForEach(ScannerMode.allCases) { item in Button(item.rawValue) { mode = item }.frame(maxWidth: .infinity).padding(.vertical, 12).background(mode == item ? Color.gray.opacity(0.55) : .clear).clipShape(Capsule()).foregroundStyle(.white) } }.padding(4).background(Color.gray.opacity(0.25)).clipShape(Capsule()) } }

struct DepthImageView: View { let frame: CGImage?; let zoom: CGFloat; var body: some View { Group { if let frame { Image(decorative: frame, scale: 1).resizable().scaledToFit().scaleEffect(zoom) } else { Color.black } }.background(.black) } }

struct PointCloudView: View { let points: [CloudPoint]; let zoom: CGFloat; var body: some View { Canvas { context, size in for point in points { let x = size.width / 2 + CGFloat(point.x * 90) * zoom; let y = size.height / 2 - CGFloat(point.y * 90) * zoom; context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(.orange)) } }.background(.black) } }
struct GridView: View { let segments: [GridSegment]; let zoom: CGFloat; var body: some View { Canvas { context, size in for segment in segments { var path = Path(); path.move(to: CGPoint(x: size.width / 2 + CGFloat(segment.a.x * 90) * zoom, y: size.height / 2 - CGFloat(segment.a.y * 90) * zoom)); path.addLine(to: CGPoint(x: size.width / 2 + CGFloat(segment.b.x * 90) * zoom, y: size.height / 2 - CGFloat(segment.b.y * 90) * zoom)); context.stroke(path, with: .color(.cyan.opacity(0.65)), lineWidth: 0.6) } }.background(.black) } }

struct MetricCard: View {
    let mode: ScannerMode
    let frame: ProcessedDepthFrame?
    let status: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode == .depth, let metrics = frame?.metrics {
                HStack {
                    metric("中心", metrics.center)
                    metric("最近", metrics.nearest)
                    metric("最遠", metrics.farthest)
                    metric("有效", metrics.validRatio.map { Float($0 * 100) }, suffix: "%")
                    metric("高可信度", metrics.highConfidenceRatio.map { Float($0 * 100) }, suffix: "%")
                }
                LinearGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue], startPoint: .leading, endPoint: .trailing).frame(height: 8).clipShape(Capsule())
            } else if mode == .pointCloud {
                Text("點數：\(frame?.points.count ?? 0)")
                Text("拖移可旋轉視角・僅繪製高可信度的深度像素。")
            } else if mode == .grid {
                Text("網格頂點：\(frame?.points.count ?? 0)")
                Text("線段：\(frame?.grid.count ?? 0)")
            } else {
                Text("點擊畫面選取測量點 A")
                Text("測距需要真實有效的深度資料")
            }
            if !status.isEmpty {
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.25))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
    @ViewBuilder private func metric(_ label: String, _ value: Float?, suffix: String = " m") -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.2f%@", $0, suffix) } ?? "—")
        }
    }
}
