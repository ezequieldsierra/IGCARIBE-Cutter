import Foundation
import Sparkle

final class UpdateManager {
    static let shared = UpdateManager()

    let updaterController: SPUStandardUpdaterController

    private init() {
        updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        configureUpdater()
    }

    private func configureUpdater() {
        let updater = updaterController.updater

        updater.automaticallyChecksForUpdates = true
        updater.updateCheckInterval = 1800
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }
}
