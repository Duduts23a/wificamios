import SwiftUI

@main
struct LiveInApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .tint(.liAccent)
        }
    }
}
