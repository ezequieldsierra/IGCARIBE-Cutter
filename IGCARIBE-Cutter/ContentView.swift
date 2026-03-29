import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Binding var isAboutPresented: Bool
    @EnvironmentObject var cutter: CutterManager
    @State private var isConnectionExpanded = true
    @State private var isBoardExpanded = true
    @State private var isPreviewExpanded = true
    @State private var isColorsExpanded = true
    @State private var isActionsExpanded = true
    @State private var isStatusExpanded = true
    @State private var isHistoryExpanded = true
    @State private var ipOctets: [String] = ["", "", "", ""]
    @State private var isTestSquareSheetPresented = false
    @State private var testSquareSize = "5"
    @State private var testSquareUnit: BoardUnit = .mm
    @FocusState private var focusedField: FocusField?
    @State private var selectedHistoryID: UUID?
    @State private var isFileImporterPresented = false
    @State private var fileImportAlertMessage: String?

    private enum FocusField: Hashable {
        case ip(Int)
        case port
        case testSquareSize
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(NSColor.windowBackgroundColor),
                    Color(NSColor.windowBackgroundColor).opacity(0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                headerSection

                Divider()
                    .opacity(0.6)

                ScrollView {
                    VStack(spacing: 6) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 6) {
                                connectionSection
                                boardSection
                                parameterSection
                                actionSection
                                statusSection
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)

                            VStack(alignment: .leading, spacing: 6) {
                                previewSection
                                colorSection
                                historySection
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(6)
                }
                .controlSize(.small)

                Button("Enviar a Cortadora") {
                    cutter.sendImportedJob()
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(PrimaryButtonStyle(accent: accentColor, fontSize: 13, cornerRadius: 10))
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
        }
        .frame(minWidth: 1000, minHeight: 780)
        .groupBoxStyle(CardGroupBoxStyle(accent: accentColor))
        .onAppear {
            ipOctets = splitHostToOctets(cutter.host)
            focusedField = nil
            clearFirstResponder()
        }
        .onChange(of: cutter.host) {
            ipOctets = splitHostToOctets(cutter.host)
        }
        .sheet(isPresented: $isTestSquareSheetPresented) {
            testSquareSheet
        }
        .sheet(isPresented: $isAboutPresented) {
            AboutView()
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [UTType.svg, UTType.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let ext = url.pathExtension.lowercased()
                let needsRelease = url.startAccessingSecurityScopedResource()
                defer {
                    if needsRelease {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if ext == "svg" {
                    cutter.importExternalSVG(url: url)
                } else if ext == "pdf" {
                    cutter.importExternalPDF(url: url)
                }
            case .failure(let error):
                fileImportAlertMessage = "No se pudo cargar el archivo: \(error.localizedDescription)"
            }
        }
        .alert(
            "No se puede enviar",
            isPresented: Binding(
                get: { cutter.alertMessage != nil },
                set: { _ in cutter.alertMessage = nil }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(cutter.alertMessage ?? "")
        }
        .alert(
            "Archivo no compatible",
            isPresented: Binding(
                get: { fileImportAlertMessage != nil },
                set: { _ in fileImportAlertMessage = nil }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(fileImportAlertMessage ?? "")
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(AppColors.slate, lineWidth: 1)
                    )

                if let logo = NSImage(named: "IGCARIBE") {
                    Image(nsImage: logo)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Text("IGC")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppColors.navy)
                }
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text("IGCARIBE-Cutter")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)

                Text("Consola de comunicación de la cortadora")
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.85))
            }

            Spacer()

        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppColors.navy)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppColors.slate.opacity(0.6), lineWidth: 1)
        )
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var connectionSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isConnectionExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Dirección IP")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            HStack(spacing: 6) {
                                ForEach(0..<4, id: \.self) { idx in
                                    TextField(
                                        "000",
                                        text: Binding(
                                            get: {
                                                ipOctets.indices.contains(idx) ? ipOctets[idx] : ""
                                            },
                                            set: { newValue in
                                                if ipOctets.indices.contains(idx) {
                                                    ipOctets[idx] = formatOctetInput(newValue)
                                                    cutter.host = ipOctets.joined(separator: ".")
                                                }
                                            }
                                        )
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 48)
                                    .font(.system(.body, design: .monospaced))
                                    .focused($focusedField, equals: .ip(idx))

                                    if idx < 3 {
                                        Text(".")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.secondary)
                                            .padding(.horizontal, 2)
                                    }
                                }
                            }
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(NSColor.controlBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Puerto")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            TextField("8080", text: $cutter.portString)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                                .focused($focusedField, equals: .port)
                        }

                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 10) {
                        Button("Probar Conexión") {
                            cutter.testConnection()
                        }
                        .frame(width: 170, height: 28)
                        .buttonStyle(SecondaryButtonStyle())

                        Button("Inicializar Cortadora") {
                            cutter.marcarLista()
                        }
                        .frame(width: 190, height: 28)
                        .buttonStyle(PrimaryButtonStyle(accent: accentColor))

                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Conexión", systemImage: "antenna.radiowaves.left.and.right")
            }
            .padding(6)
        }
    }

    private var boardSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isBoardExpanded) {
                    HStack(spacing: 10) {
                    parameterField(
                        title: "Ancho (\(cutter.boardUnit.label))",
                        placeholder: "900",
                        text: Binding(
                            get: { cutter.boardWidthDisplayString },
                            set: { newValue in cutter.updateBoardWidthDisplay(newValue) }
                        ),
                        width: 140
                    )

                    parameterField(
                        title: "Alto (\(cutter.boardUnit.label))",
                        placeholder: "600",
                        text: Binding(
                            get: { cutter.boardHeightDisplayString },
                            set: { newValue in cutter.updateBoardHeightDisplay(newValue) }
                        ),
                        width: 140
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Unidad")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Picker("Unidad", selection: Binding(
                            get: { cutter.boardUnit },
                            set: { newValue in cutter.boardUnit = newValue }
                        )) {
                            ForEach(BoardUnit.allCases) { unit in
                                Text(unit.label).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 80, alignment: .leading)
                        .pickerStyle(.menu)
                    }

                    Spacer()
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Tamaño de mesa", systemImage: "ruler")
            }
            .padding(6)
        }
    }

    private var parameterSection: some View {
        GroupBox {
            HStack(spacing: 12) {
                parameterField(
                    title: "Offset de cuchilla",
                    placeholder: "0.35",
                    text: $cutter.bladeOffset,
                    width: 110
                )

                parameterField(
                    title: "Sobre corte",
                    placeholder: "0.40",
                    text: $cutter.overcut,
                    width: 110
                )

                parameterField(
                    title: "Giro de cuchilla",
                    placeholder: "1.00",
                    text: $cutter.turnKnife,
                    width: 110
                )

                parameterField(
                    title: "Segmento",
                    placeholder: "1",
                    text: $cutter.segment,
                    width: 100
                )

                Spacer()
            }
            .padding(.top, 8)
            .padding(6)
        } label: {
            sectionHeader("Parámetros de corte", systemImage: "slider.horizontal.3")
        }
        .padding(6)
    }

    private var previewSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isPreviewExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Actualizar Selección") {
                            cutter.refreshSelectionPlaceholder()
                        }
                        .frame(width: 160, height: 24)
                        .buttonStyle(SecondaryButtonStyle(variant: .deep))

                        Button("Cargar Archivo") {
                            isFileImporterPresented = true
                        }
                        .frame(width: 140, height: 24)
                        .buttonStyle(SecondaryButtonStyle(variant: .navy))

                        Button("Limpiar") {
                            cutter.clearImportedData()
                        }
                        .frame(width: 90, height: 24)
                        .buttonStyle(SecondaryButtonStyle(variant: .navy))

                        Spacer()
                    }

                    PreviewCanvasView(
                        boardWidth: cutter.boardWidth,
                        boardHeight: cutter.boardHeight,
                        polylines: cutter.previewPolylines,
                        previewImage: cutter.previewImage
                    )
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Vista previa", systemImage: "eye")
            }
            .padding(6)
        }
    }

    private var colorSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isColorsExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    if cutter.detectedColors.isEmpty {
                        Text("Sin datos cargados")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        Text("\(cutter.detectedColors.count) color(es)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    VStack(spacing: 0) {
                        HStack {
                            Text("Color")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text("Ruta")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 160, alignment: .leading)

                            Text("Repetir")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 90, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color(NSColor.controlBackgroundColor))

                        Divider()

                        if cutter.detectedColors.isEmpty {
                            HStack {
                                Text("Esperando SVG importado")
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            .padding(10)
                        } else {
                            List {
                                ForEach(cutter.detectedColors) { row in
                                    HStack {
                                        HStack(spacing: 8) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(colorFromHex(row.name))
                                                .frame(width: 28, height: 18)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 4)
                                                        .stroke(Color.black.opacity(0.15), lineWidth: 1)
                                                )

                                            Text(row.name)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        if row.route == .marks {
                                            Text("Marcas de lectura")
                                                .foregroundColor(.secondary)
                                                .frame(width: 160, alignment: .leading)
                                        } else {
                                            Picker(
                                                "",
                                                selection: Binding(
                                                    get: { row.route },
                                                    set: { newValue in
                                                        cutter.updateRoute(for: row.name, route: newValue)
                                                    }
                                                )
                                            ) {
                                                ForEach(CutterRoute.allCases.filter { $0 != .marks }) { route in
                                                    Text(route.rawValue).tag(route)
                                                }
                                            }
                                            .labelsHidden()
                                            .frame(width: 160, alignment: .leading)
                                            .pickerStyle(.menu)
                                        }

                                        if row.route == .ignore || row.route == .marks {
                                            Text("—")
                                                .foregroundColor(.secondary)
                                                .frame(width: 90, alignment: .leading)
                                        } else {
                                            TextField(
                                                "1",
                                                text: Binding(
                                                    get: { String(row.repeatCount) },
                                                    set: { newValue in
                                                        if let value = Int(formatRepeatInput(newValue)) {
                                                            cutter.updateRepeatCount(for: row.name, repeatCount: value)
                                                        }
                                                    }
                                                )
                                            )
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 70)
                                            .frame(width: 90, alignment: .leading)
                                        }
                                    }
                                    .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
                                }
                                .onMove { indices, newOffset in
                                    cutter.moveDetectedColors(from: indices, to: newOffset)
                                }
                            }
                            .listStyle(.plain)
                            .frame(minHeight: 140, maxHeight: 260)
                        }
                    }
                    .background(Color(NSColor.textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                    )
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Colores detectados", systemImage: "paintpalette")
            }
            .padding(6)
        }
    }

    private var historySection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isHistoryExpanded) {
                VStack(alignment: .leading, spacing: 6) {
                    if cutter.historyItems.isEmpty {
                        Text("Sin historial")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        Picker("Historial", selection: selectedHistoryBinding) {
                            ForEach(cutter.historyItems) { item in
                                Text(item.name).tag(item.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack {
                        Button("Limpiar Historial") {
                            cutter.clearHistory()
                        }
                        .frame(width: 160, height: 26)
                        .buttonStyle(SecondaryButtonStyle(variant: .navy))

                        Button("Refrescar Historial") {
                            cutter.refreshHistory()
                        }
                        .frame(width: 160, height: 26)
                        .buttonStyle(SecondaryButtonStyle(variant: .deep))

                        Spacer()
                    }
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Historial", systemImage: "clock.arrow.circlepath")
            }
            .padding(6)
        }
    }

    private var actionSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isActionsExpanded) {
                HStack(spacing: 10) {
                    Button("Vista Previa") {
                        cutter.previewJob()
                    }
                    .frame(width: 150, height: 28)
                    .buttonStyle(SecondaryButtonStyle(variant: .deep))

                    Button("Enviar Cuadrado de Prueba") {
                        isTestSquareSheetPresented = true
                    }
                    .frame(width: 190, height: 28)
                    .buttonStyle(SecondaryButtonStyle(variant: .deep))

                    Spacer()
                }
                .padding(.top, 8)
            } label: {
                sectionHeader("Acciones", systemImage: "paperplane")
            }
            .padding(6)
        }
    }

    private var statusSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isStatusExpanded) {
                Text(cutter.status)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(NSColor.textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                    )
                    .padding(.top, 8)
            } label: {
                sectionHeader("Estado", systemImage: "waveform.path.ecg")
            }
            .padding(10)
        }
    }

    private func parameterField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        width: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)

            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
        }
    }

    private func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()

        if cleaned.count == 6 {
            var rgb: UInt64 = 0
            Scanner(string: cleaned).scanHexInt64(&rgb)

            let r = Double((rgb & 0xFF0000) >> 16) / 255.0
            let g = Double((rgb & 0x00FF00) >> 8) / 255.0
            let b = Double(rgb & 0x0000FF) / 255.0

            return Color(red: r, green: g, blue: b)
        }

        if cleaned.count == 8 {
            var rgba: UInt64 = 0
            Scanner(string: cleaned).scanHexInt64(&rgba)

            let r = Double((rgba & 0xFF000000) >> 24) / 255.0
            let g = Double((rgba & 0x00FF0000) >> 16) / 255.0
            let b = Double((rgba & 0x0000FF00) >> 8) / 255.0
            let a = Double(rgba & 0x000000FF) / 255.0

            return Color(red: r, green: g, blue: b, opacity: a)
        }

        return .primary
    }

    private var testSquareSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enviar Cuadrado de Prueba")
                .font(.system(size: 16, weight: .semibold))

            Text("Define El Tamaño y La Unidad.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

                HStack(spacing: 10) {
                TextField("50", text: $testSquareSize)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .focused($focusedField, equals: .testSquareSize)

                Picker("Unidad", selection: $testSquareUnit) {
                    ForEach(BoardUnit.allCases) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
                .labelsHidden()
                .frame(width: 80)
                .pickerStyle(.menu)

                Spacer()
            }

            HStack {
                Spacer()

                Button("Cancelar") {
                    isTestSquareSheetPresented = false
                }
                .buttonStyle(SecondaryButtonStyle())

                Button("Enviar") {
                    let cleaned = testSquareSize
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: ",", with: ".")

                    if let value = Double(cleaned), value > 0 {
                        cutter.sendTestSquare(size: CGFloat(value), unit: testSquareUnit)
                        isTestSquareSheetPresented = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(PrimaryButtonStyle(accent: accentColor))
            }
        }
        .padding(10)
        .frame(width: 280)
    }

    private struct CardGroupBoxStyle: GroupBoxStyle {
        let accent: Color

        func makeBody(configuration: Configuration) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                configuration.label
                    .foregroundColor(.primary)
                configuration.content
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppColors.slate.opacity(0.5), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 4, x: 0, y: 1)
        }
    }

    private struct PrimaryButtonStyle: ButtonStyle {
        let accent: Color
        var fontSize: CGFloat = 12
        var cornerRadius: CGFloat = 8

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: fontSize, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(accent.opacity(configuration.isPressed ? 0.85 : 1.0))
                )
                .foregroundColor(.white)
                .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 2)
        }
    }

    private struct SecondaryButtonStyle: ButtonStyle {
        enum Variant {
            case navy
            case deep
        }

        var variant: Variant = .navy

        func makeBody(configuration: Configuration) -> some View {
            let fillColor: Color = (variant == .deep) ? AppColors.deep : AppColors.navy
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(AppColors.slate, lineWidth: 1)
                )
                .foregroundColor(.white)
                .opacity(configuration.isPressed ? 0.85 : 1.0)
        }
    }

    private struct GhostButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(NSColor.windowBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(AppColors.slate, lineWidth: 1)
                )
                .foregroundColor(AppColors.slate)
                .opacity(configuration.isPressed ? 0.8 : 1.0)
        }
    }

    private enum AppColors {
        static let navy = Color(red: 0.0078, green: 0.1176, blue: 0.2588) // #021e42
        static let slate = Color(red: 0.2235, green: 0.2392, blue: 0.2745) // #393d46
        static let blue = Color(red: 0.0980, green: 0.3098, blue: 0.5686) // #194f91
        static let deep = Color(red: 0.1059, green: 0.2078, blue: 0.3647) // #1b355d
    }

    private var accentColor: Color {
        AppColors.blue
    }

    private func sectionHeader(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundColor(AppColors.blue)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .textCase(.uppercase)
                .kerning(0.6)
        }
    }

    private func splitHostToOctets(_ host: String) -> [String] {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { String($0) }
        let padded = parts + Array(repeating: "", count: max(0, 4 - parts.count))
        return Array(padded.prefix(4)).map { formatOctetInput($0) }
    }

    private func formatOctetInput(_ raw: String) -> String {
        let filtered = raw.filter { $0.isNumber }
        let trimmed = String(filtered.prefix(3))
        guard let value = Int(trimmed) else { return "" }
        let clamped = min(max(value, 0), 255)
        return String(clamped)
    }

    private func formatRepeatInput(_ raw: String) -> String {
        let filtered = raw.filter { $0.isNumber }
        let trimmed = String(filtered.prefix(2))
        return trimmed.isEmpty ? "1" : trimmed
    }

    private var selectedHistoryBinding: Binding<UUID> {
        Binding(
            get: {
                selectedHistoryID ?? cutter.historyItems.first?.id ?? UUID()
            },
            set: { newValue in
                selectedHistoryID = newValue
                if let item = cutter.historyItems.first(where: { $0.id == newValue }) {
                    cutter.loadHistoryItem(item)
                }
            }
        )
    }

    private func clearFirstResponder() {
        let clearAction: () -> Void = {
            _ = NSApp.keyWindow?.makeFirstResponder(nil)
        }
        if Thread.isMainThread {
            clearAction()
        } else {
            DispatchQueue.main.async(qos: .userInteractive, execute: clearAction)
        }
    }

}

#Preview {
    ContentView(isAboutPresented: .constant(false))
        .environmentObject(CutterManager.shared)
}
