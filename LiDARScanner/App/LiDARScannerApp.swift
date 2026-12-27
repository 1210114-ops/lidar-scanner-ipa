import SwiftUI

@main
struct LiDARScannerApp: App {
    @StateObject private var session = LiDARSessionManager()

    var body: some Scene {
        WindowGroup {
            ScannerView(session: session)
                .preferredColorScheme(.dark)
        }
    }
}
