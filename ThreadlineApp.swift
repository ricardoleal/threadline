import SwiftUI

@main
struct ThreadlineApp: App {
    @NSApplicationDelegateAdaptor(ThreadlineAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
            }
    }
}
