import SwiftUI
import UIKit

@main
struct PianoleafApp: App {
    @StateObject private var model = PianoModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .onAppear {
                    UIApplication.shared.isIdleTimerDisabled = true
                    #if targetEnvironment(macCatalyst)
                        // On a Mac the window can be resized; keep it big enough for the controls and keys.
                        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                            scene.sizeRestrictions?.minimumSize = CGSize(width: 1100, height: 720)
                            scene.title = "Pianoleaf"
                        }
                    #endif
                }
        }
    }
}
