import SwiftUI

@main
struct IGCARIBECutterSenderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var isAboutPresented = false
    private let updateManager = UpdateManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView(isAboutPresented: $isAboutPresented)
                .environmentObject(CutterManager.shared)
        }
        .defaultSize(width: 1080, height: 820)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Acerca de...") {
                    isAboutPresented = true
                }
            }
        }
    }
}
