import LabFeature
import SwiftUI

@main
struct MatterLabApp: App {
    var body: some Scene {
        #if os(macOS)
        // One window: each would open a controller of its own on the same fabric.
        Window("Matter Lab", id: "lab") { RootView() }.defaultSize(width: 900, height: 640)
        #else
        WindowGroup { RootView() }
        #endif
    }
}
