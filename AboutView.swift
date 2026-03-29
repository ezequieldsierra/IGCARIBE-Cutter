import SwiftUI

struct AboutView: View {
    private let updateManager = UpdateManager.shared
    @Environment(\.dismiss) private var dismiss

    private var appVersionText: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let shortText = shortVersion?.isEmpty == false ? shortVersion! : "?"
        if let build = buildVersion, !build.isEmpty {
            return "Versión \(shortText) (\(build))"
        }
        return "Versión \(shortText)"
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 14) {
                Text("IGCARIBE-Cutter")
                    .font(.system(size: 18, weight: .semibold))

                Text(appVersionText)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                Button("Buscar Actualizaciones") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        updateManager.checkForUpdates()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .frame(width: 320)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .padding(8)
        }
    }
}

#Preview {
    AboutView()
}
