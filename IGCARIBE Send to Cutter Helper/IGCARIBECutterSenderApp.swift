import SwiftUI

@main
struct IGCARIBECutterSenderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var isAboutPresented = false

    var body: some Scene {
        WindowGroup {
            ContentView(isAboutPresented: $isAboutPresented)
                .environmentObject(CutterManager.shared)
        }
        .defaultSize(width: 800, height: 540)
        .windowResizability(.contentSize)
        .sheet(isPresented: $isAboutPresented) {
            AboutView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Acerca de IGCARIBE Envío a Cortadora") {
                    isAboutPresented = true
                }
            }
        }
    }
}
