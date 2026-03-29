import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appWindowTitle = "IGCARIBE-Cutter"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.updateWindowTitles()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            CutterManager.shared.importLatestAvailableSVG()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        updateWindowTitles()
        CutterManager.shared.refreshSelectionPlaceholder()
    }

    private func updateWindowTitles() {
        NSApp.windows.forEach { window in
            window.title = appWindowTitle
        }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard let first = filenames.first else { return }
        let url = URL(fileURLWithPath: first)
        CutterManager.shared.importSVG(from: url)
        sender.reply(toOpenOrPrint: .success)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        updateWindowTitles()
        if !flag {
            sender.windows.first?.makeKeyAndOrderFront(nil)
        } else {
            sender.windows.forEach { window in
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}
