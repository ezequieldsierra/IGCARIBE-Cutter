import SwiftUI

struct AboutView: View {
    private let updateURL = URL(string: "https://igcaribe.com/updates")

    var body: some View {
        VStack(spacing: 14) {
            Text("IGCARIBE Envío a Cortadora")
                .font(.system(size: 18, weight: .semibold))

            Text("Versión 1.0")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Text("Creado por Ezequiel Sierra")
                .font(.system(size: 12, weight: .medium))

            Text("esierra@igcaribe.com")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Button("Buscar Actualizaciones") {
                if let updateURL {
                    NSWorkspace.shared.open(updateURL)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .frame(width: 320)
    }
}

#Preview {
    AboutView()
}
