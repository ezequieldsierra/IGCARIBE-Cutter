import Foundation
import Sparkle

final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()

    let updaterController: SPUStandardUpdaterController

    private init() {
        updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        configureUpdater()
    }

    private func configureUpdater() {
        guard let updater = updaterController.updater else { return }

        if let url = URL(string: "https://ezequieldsierra.github.io/IGCARIBE-Send-to-Cutter/appcast.xml") {
            updater.feedURL = url
        }

        updater.automaticallyChecksForUpdates = true
        updater.updateCheckInterval = 1800
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }
}
