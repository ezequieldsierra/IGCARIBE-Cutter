import Foundation
import SwiftUI
import Combine
import Darwin

final class CutterManager: ObservableObject {
    static let shared = CutterManager()

    @Published var status: String = "Listo."
    @Published var detectedColors: [CutterColorRow] = []
    @Published var previewPolylines: [PreviewPolyline] = []
    @Published var alertMessage: String?
    @Published var historyItems: [HistoryItem] = []
    @Published var lastImportedSVGURL: URL?
    @Published var lastImportedDisplayName: String?

    @AppStorage("cutter_ip") var host: String = "192.168.30.200"
    @AppStorage("cutter_port") var portString: String = "8080"

    @AppStorage("blade_offset") var bladeOffset: String = "0.35"
    @AppStorage("overcut") var overcut: String = "0.40"
    @AppStorage("turn_knife") var turnKnife: String = "1.00"
    @AppStorage("segment_value") var segment: String = "1"

    @AppStorage("board_width_mm") var boardWidthString: String = "900"
    @AppStorage("board_height_mm") var boardHeightString: String = "600"
    @AppStorage("board_unit") private var boardUnitRaw: String = BoardUnit.mm.rawValue

    private init() {
        refreshHistory()
    }

    var boardUnit: BoardUnit {
        get { BoardUnit(rawValue: boardUnitRaw) ?? .mm }
        set { boardUnitRaw = newValue.rawValue }
    }

    var port: UInt16 {
        UInt16(portString.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8080
    }

    var boardWidth: CGFloat {
        CGFloat(parseInputNumber(boardWidthString) ?? 900)
    }

    var boardHeight: CGFloat {
        CGFloat(parseInputNumber(boardHeightString) ?? 600)
    }

    var boardWidthDisplayString: String {
        Self.formatNumber(displayValue(fromMillimeters: boardWidth))
    }

    var boardHeightDisplayString: String {
        Self.formatNumber(displayValue(fromMillimeters: boardHeight))
    }

    func updateBoardWidthDisplay(_ text: String) {
        guard let value = parseInputNumber(text) else { return }
        boardWidthString = Self.formatNumber(millimetersValue(fromDisplay: CGFloat(value)))
    }

    func updateBoardHeightDisplay(_ text: String) {
        guard let value = parseInputNumber(text) else { return }
        boardHeightString = Self.formatNumber(millimetersValue(fromDisplay: CGFloat(value)))
    }

    func importSVG(from url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            Thread.sleep(forTimeInterval: 0.35)

            let path = url.path

            guard FileManager.default.fileExists(atPath: path) else {
                DispatchQueue.main.async {
                    self.status = "Error al importar SVG: el archivo no existe"
                }
                return
            }

            do {
                let imported = try SVGImportManager.load(from: url)

                let colorRows = imported.colors.map {
                    CutterColorRow(name: $0, route: Self.defaultRoute(for: $0), repeatCount: 1)
                }

                let routeMap = Dictionary(uniqueKeysWithValues: colorRows.map { ($0.name, $0.route) })

                let preview = imported.polylines.map { poly -> PreviewPolyline in
                    let route = routeMap[poly.colorName] ?? .ignore
                    return PreviewPolyline(route: route, colorName: poly.colorName, points: poly.points)
                }

                DispatchQueue.main.async {
                    self.boardWidthString = Self.formatNumber(imported.boardWidth)
                    self.boardHeightString = Self.formatNumber(imported.boardHeight)
                    self.detectedColors = Self.sortedColors(colorRows)
                    self.previewPolylines = preview
                    let displayName = self.readDisplayName(from: url) ?? url.lastPathComponent
                    self.status = "SVG importado: \(displayName)"
                    self.lastImportedSVGURL = url
                    self.lastImportedDisplayName = displayName
                }

            } catch let error as LocalizedError {
                DispatchQueue.main.async {
                    self.status = "Error al importar SVG: \(error.errorDescription ?? error.localizedDescription)"
                }
            } catch {
                DispatchQueue.main.async {
                    self.status = "Error al importar SVG: \(error.localizedDescription)"
                }
            }
        }
    }

    func importExternalSVG(url: URL) {
        let baseFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter")

        guard let baseFolder else { return }

        let historyFolder = baseFolder.appendingPathComponent("History")
        let displayBase = url.deletingPathExtension().lastPathComponent
        let dateStamp = Self.historyDateStamp()
        let baseName = "\(displayBase)_\(dateStamp)"
        let uniqueName = Self.uniqueHistoryBaseName(Self.stripTrailingSuffix(baseName), in: historyFolder)

        let currentURL = baseFolder.appendingPathComponent("igcutter_current_selection.svg")
        let nameURL = baseFolder.appendingPathComponent("igcutter_current_selection_name.txt")
        let historySVGURL = historyFolder.appendingPathComponent(uniqueName).appendingPathExtension("svg")

        do {
            if !FileManager.default.fileExists(atPath: baseFolder.path) {
                try FileManager.default.createDirectory(at: baseFolder, withIntermediateDirectories: true)
            }
            if !FileManager.default.fileExists(atPath: historyFolder.path) {
                try FileManager.default.createDirectory(at: historyFolder, withIntermediateDirectories: true)
            }

            if FileManager.default.fileExists(atPath: currentURL.path) {
                try FileManager.default.removeItem(at: currentURL)
            }

            try FileManager.default.copyItem(at: url, to: currentURL)
            try FileManager.default.copyItem(at: url, to: historySVGURL)
            try uniqueName.write(to: nameURL, atomically: true, encoding: .utf8)

            DispatchQueue.main.async {
                self.lastImportedDisplayName = uniqueName
                self.lastImportedSVGURL = currentURL
                self.refreshHistory()
                self.importSVG(from: currentURL)
                self.status = "SVG importado: \(uniqueName)"
            }
        } catch {
            DispatchQueue.main.async {
                self.status = "No se pudo cargar el archivo: \(error.localizedDescription)"
            }
        }
    }
    
    func refreshSelectionPlaceholder() {
        if let latest = latestHistorySVGURL() {
            importSVG(from: latest)
            return
        }

        let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter")
            .appendingPathComponent("igcutter_current_selection.svg")
            .path ?? ""

        guard FileManager.default.fileExists(atPath: path) else {
            updateStatus("No se encontró SVG en Application Support")
            return
        }

        importSVG(from: URL(fileURLWithPath: path))
    }

    func importLatestAvailableSVG() {
        if let latest = latestHistorySVGURL() {
            importSVG(from: latest)
            return
        }

        refreshSelectionPlaceholder()
    }
    
    
    func previewJob() {
        if effectivePreviewPolylines().isEmpty {
            updateStatus("No hay geometría importada")
        } else {
            updateStatus("Vista previa lista")
        }
    }

    func clearImportedData() {
        DispatchQueue.main.async {
            self.detectedColors = []
            self.previewPolylines = []
            self.status = "Limpio"
        }
    }

    func updateRoute(for colorName: String, route: CutterRoute) {
        if let idx = detectedColors.firstIndex(where: { $0.name == colorName }) {
            detectedColors[idx].route = route
        }

        detectedColors = Self.sortedColors(detectedColors)

        for i in previewPolylines.indices {
            if previewPolylines[i].colorName == colorName {
                previewPolylines[i].route = route
            }
        }
    }

    func updateRepeatCount(for colorName: String, repeatCount: Int) {
        let sanitized = max(repeatCount, 1)
        if let idx = detectedColors.firstIndex(where: { $0.name == colorName }) {
            detectedColors[idx].repeatCount = sanitized
        }
    }

    func sendImportedJob() {
        let polylines = makeCutterPolylinesFromImportedData()

        guard !polylines.isEmpty else {
            updateStatus("No hay geometría válida para enviar")
            alertMessage = "No hay rutas seleccionadas. Asigna al menos un color a Izquierda (P0) o Derecha (P1) antes de enviar."
            return
        }

        let job = JobBuilder.makeJob(polylines: polylines)
        saveHistory(job: job)
        send(job: job, readReply: true)
    }

    func sendTestSquare() {
        let job = JobBuilder.makeTestSquareJob(route: .left)
        send(job: job, readReply: true)
    }

    func sendTestSquare(size: CGFloat, unit: BoardUnit) {
        let sizeMm = Self.convertToMillimeters(value: size, unit: unit)
        let sizeUnits = Int((sizeMm * Self.cutterScale).rounded())
        let job = JobBuilder.makeTestSquareJob(route: .left, size: sizeUnits)
        send(job: job, readReply: true)
    }

    func initializeCutter() {
        let job = JobBuilder.makeInitializeJob()
        send(job: job, readReply: true)
    }

    func marcarLista() {
        updateStatus("Cortadora lista")
    }

    func testConnection() {
        DispatchQueue.global(qos: .userInitiated).async {
            self.updateStatus("Probando conexión...")

            switch self.openSocket() {
            case .success(let sock):
                close(sock)
                self.updateStatus("Conexión exitosa")
            case .failure(let error):
                self.updateStatus("Conexión fallida: \(error.localizedDescription)")
            }
        }
    }

    private func effectivePreviewPolylines() -> [PreviewPolyline] {
        previewPolylines.filter { $0.route != .ignore && $0.points.count >= 2 }
    }

    private func makeCutterPolylinesFromImportedData() -> [CutterPolyline] {
        let scale: CGFloat = 40.0
        let width = boardWidth
        let height = boardHeight

        let repeatsMap = Dictionary(
            uniqueKeysWithValues: detectedColors.map { ($0.name, $0.repeatCount) }
        )

        return effectivePreviewPolylines().flatMap { poly -> [CutterPolyline] in
            guard let first = poly.points.first else { return [] }

            var commands: [CutterPathCommand] = []

            let firstMapped = mapToCutterCoordinates(point: first, boardWidth: width, boardHeight: height)
            commands.append(
                CutterPathCommand(
                    .move,
                    CutterPoint(
                        Int((firstMapped.x * scale).rounded()),
                        Int((firstMapped.y * scale).rounded())
                    )
                )
            )

            commands.append(
                CutterPathCommand(
                    .draw,
                    CutterPoint(
                        Int((firstMapped.x * scale).rounded()),
                        Int((firstMapped.y * scale).rounded())
                    )
                )
            )

            for point in poly.points.dropFirst() {
                let mapped = mapToCutterCoordinates(point: point, boardWidth: width, boardHeight: height)
                commands.append(
                    CutterPathCommand(
                        .draw,
                        CutterPoint(
                            Int((mapped.x * scale).rounded()),
                            Int((mapped.y * scale).rounded())
                        )
                    )
                )
            }

            let repeatCount = max(repeatsMap[poly.colorName] ?? 1, 1)
            return (0..<repeatCount).map { _ in
                CutterPolyline(route: poly.route, commands: commands)
            }
        }
    }

    private func mapToCutterCoordinates(point: CGPoint, boardWidth: CGFloat, boardHeight: CGFloat) -> CGPoint {
        // Cortadora: origen en esquina inferior derecha.
        // Preview/SVG: origen en esquina superior izquierda.
        return CGPoint(
            x: boardWidth - point.x,
            y: boardHeight - point.y
        )
    }

    func send(job: String, readReply: Bool = false) {
        DispatchQueue.global(qos: .userInitiated).async {
            self.updateStatus("Conectando a la cortadora...")

            switch self.openSocket() {
            case .failure(let error):
                self.updateStatus("Conexión fallida: \(error.localizedDescription)")

            case .success(let sock):
                defer { close(sock) }

                let payload = Array(job.utf8)
                let sent = payload.withUnsafeBytes { ptr in
                    write(sock, ptr.baseAddress!, payload.count)
                }

                if sent < 0 {
                    let err = errno
                    self.updateStatus("Error al enviar (\(err)): \(String(cString: strerror(err)))")
                    return
                }

                if sent != payload.count {
                    self.updateStatus("Envío parcial: \(sent)/\(payload.count) bytes")
                    return
                }

                if readReply {
                    let reply = self.readSocketReply(sock: sock)
                    if let reply, !reply.isEmpty {
                        self.updateStatus("Trabajo enviado correctamente | Respuesta: \(reply)")
                    } else {
                        self.updateStatus("Trabajo enviado correctamente")
                    }
                } else {
                    self.updateStatus("Trabajo enviado correctamente")
                }
            }
        }
    }

    private func openSocket() -> Result<Int32, Error> {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        if sock < 0 {
            let err = errno
            return .failure(socketError(code: err))
        }

        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian

        var sinAddr = in_addr()
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)

        if inet_pton(AF_INET, cleanHost, &sinAddr) != 1 {
            close(sock)
            return .failure(
                NSError(
                    domain: "Socket",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "IP inválida"]
                )
            )
        }

        addr.sin_addr = sinAddr

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if result < 0 {
            let err = errno
            close(sock)
            return .failure(socketError(code: err))
        }

        return .success(sock)
    }

    private func readSocketReply(sock: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let received = read(sock, &buffer, buffer.count)

        guard received > 0 else { return nil }

        let data = Data(buffer.prefix(received))
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func socketError(code: Int32) -> NSError {
        NSError(
            domain: "Socket",
            code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))]
        )
    }

    private func updateStatus(_ text: String) {
        DispatchQueue.main.async {
            self.status = text
        }
    }

    private static func formatNumber(_ value: CGFloat) -> String {
        let d = Double(value)
        if abs(d.rounded() - d) < 0.0001 {
            return String(Int(d.rounded()))
        }
        return String(format: "%.3f", d)
    }

    private static let cutterScale: CGFloat = 40.0

    private static func convertToMillimeters(value: CGFloat, unit: BoardUnit) -> CGFloat {
        switch unit {
        case .mm:
            return value
        case .cm:
            return value * 10
        case .inch:
            return value * 25.4
        case .pt:
            return value * 25.4 / 72
        case .px:
            return value * 25.4 / 96
        }
    }

    private func parseInputNumber(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(cleaned)
    }

    private func displayValue(fromMillimeters value: CGFloat) -> CGFloat {
        switch boardUnit {
        case .mm:
            return value
        case .cm:
            return value / 10
        case .inch:
            return value / 25.4
        case .pt:
            return value * 72 / 25.4
        case .px:
            return value * 96 / 25.4
        }
    }

    private func millimetersValue(fromDisplay value: CGFloat) -> CGFloat {
        switch boardUnit {
        case .mm:
            return value
        case .cm:
            return value * 10
        case .inch:
            return value * 25.4
        case .pt:
            return value * 25.4 / 72
        case .px:
            return value * 25.4 / 96
        }
    }

    private static func defaultRoute(for colorName: String) -> CutterRoute {
        let key = colorName.lowercased()

        if key.contains("crease") || key.contains("hend") || key.contains("score") || key.contains("fold") {
            return .right
        }

        if key.contains("cut") || key.contains("contour") || key.contains("perf") || key.contains("kiss") {
            return .left
        }

        return .ignore
    }

    private static func sortedColors(_ rows: [CutterColorRow]) -> [CutterColorRow] {
        func rank(_ route: CutterRoute) -> Int {
            switch route {
            case .left:
                return 0
            case .right:
                return 1
            case .ignore:
                return 2
            }
        }

        return rows.sorted {
            let r0 = rank($0.route)
            let r1 = rank($1.route)
            if r0 != r1 { return r0 < r1 }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func refreshHistory() {
        migrateLegacyHistoryIfNeeded()
        normalizeHistoryDuplicateSuffixesIfNeeded()

        let folder = historyFolderURL()
        var items: [HistoryItem] = []

        if let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for svgURL in files where svgURL.pathExtension.lowercased() == "svg" {
                let base = svgURL.deletingPathExtension().lastPathComponent
                let jobURL = svgURL.deletingPathExtension().appendingPathExtension("txt")
                let date = (try? svgURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let name = Self.historyDisplayName(from: base)

                items.append(
                    HistoryItem(
                        name: name,
                        date: date,
                        svgURL: svgURL,
                        jobURL: jobURL
                    )
                )
            }
        }

        historyItems = items.sorted { $0.date > $1.date }
    }

    func clearHistory() {
        let folder = historyFolderURL()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for file in files {
            try? FileManager.default.removeItem(at: file)
        }

        historyItems = []
        updateStatus("Historial limpiado")
    }

    private func latestHistorySVGURL() -> URL? {
        if let first = historyItems.sorted(by: { $0.date > $1.date }).first {
            return first.svgURL
        }

        let folder = historyFolderURL()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let svgFiles = files.filter { $0.pathExtension.lowercased() == "svg" }
        let sorted = svgFiles.sorted {
            let d0 = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
            let d1 = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
            return d0 > d1
        }

        return sorted.first
    }

    func loadHistoryItem(_ item: HistoryItem) {
        importSVG(from: item.svgURL)
    }

    private func saveHistory(job: String) {
        guard let sourceURL = lastImportedSVGURL else { return }

        let folder = historyFolderURL()
        let dateStamp = Self.historyDateStamp()
        let docName = sourceURL.deletingPathExtension().lastPathComponent
        let baseName = lastImportedDisplayName ?? "\(docName)_\(dateStamp)"
        let sanitizedBaseName = Self.stripTrailingSuffix(baseName)
        let uniqueBaseName = Self.uniqueHistoryBaseName(sanitizedBaseName, in: folder)

        let svgDest = folder.appendingPathComponent(uniqueBaseName).appendingPathExtension("svg")
        let jobDest = folder.appendingPathComponent(uniqueBaseName).appendingPathExtension("txt")

        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try FileManager.default.copyItem(at: sourceURL, to: svgDest)
            try job.write(to: jobDest, atomically: true, encoding: .utf8)
            refreshHistory()
        } catch {
            updateStatus("No se pudo guardar el historial: \(error.localizedDescription)")
        }
    }

    private func historyFolderURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("IGCARIBE Send to Cutter")
            .appendingPathComponent("History")
    }

    private func readDisplayName(from url: URL) -> String? {
        let nameFile = url.deletingLastPathComponent().appendingPathComponent("igcutter_current_selection_name.txt")
        guard FileManager.default.fileExists(atPath: nameFile.path),
              let raw = try? String(contentsOf: nameFile, encoding: .utf8) else {
            return url.deletingPathExtension().lastPathComponent
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? url.deletingPathExtension().lastPathComponent : trimmed
    }

    private static func historyDateStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private static func uniqueHistoryBaseName(_ baseName: String, in folder: URL) -> String {
        var candidate = baseName
        var index = 2

        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).appendingPathExtension("svg").path)
            || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).appendingPathExtension("txt").path) {
            candidate = "\(baseName) (\(index))"
            index += 1
        }

        return candidate
    }

    private static func stripTrailingSuffix(_ baseName: String) -> String {
        let pattern = "^(.*) \\(\\d+\\)$"
        if let regex = try? NSRegularExpression(pattern: pattern, options: []),
           let match = regex.firstMatch(in: baseName, options: [], range: NSRange(location: 0, length: baseName.count)),
           let range = Range(match.range(at: 1), in: baseName) {
            return String(baseName[range])
        }
        return baseName
    }

    private func migrateLegacyHistoryIfNeeded() {
        let folder = historyFolderURL()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let svgFiles = files.filter { $0.pathExtension.lowercased() == "svg" }
        guard !svgFiles.isEmpty else { return }

        let legacyPattern = "^(\\d{8})_(\\d{6})_(.*)$"
        let regex = try? NSRegularExpression(pattern: legacyPattern, options: [])

        for svgURL in svgFiles {
            let base = svgURL.deletingPathExtension().lastPathComponent
            guard let regex,
                  let match = regex.firstMatch(in: base, options: [], range: NSRange(location: 0, length: base.count)),
                  let dateRange = Range(match.range(at: 1), in: base),
                  let nameRange = Range(match.range(at: 3), in: base) else {
                continue
            }

            let ymd = String(base[dateRange])
            let date = "\(ymd.prefix(4))-\(ymd.dropFirst(4).prefix(2))-\(ymd.suffix(2))"
            let docName = String(base[nameRange])

            let newBase = "\(docName)_\(date)"
            let uniqueBase = Self.uniqueHistoryBaseName(newBase, in: folder)

            let newSVGURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("svg")
            let oldJobURL = svgURL.deletingPathExtension().appendingPathExtension("txt")
            let newJobURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("txt")

            do {
                try FileManager.default.moveItem(at: svgURL, to: newSVGURL)
                if FileManager.default.fileExists(atPath: oldJobURL.path) {
                    try FileManager.default.moveItem(at: oldJobURL, to: newJobURL)
                }
            } catch {
                continue
            }
        }
    }

    private func normalizeHistoryDuplicateSuffixesIfNeeded() {
        let folder = historyFolderURL()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let svgFiles = files.filter { $0.pathExtension.lowercased() == "svg" }
        guard !svgFiles.isEmpty else { return }

        let pattern = "^(.*) \\(\\d+\\) \\((\\d+)\\)$"
        let regex = try? NSRegularExpression(pattern: pattern, options: [])

        for svgURL in svgFiles {
            let base = svgURL.deletingPathExtension().lastPathComponent
            guard let regex,
                  let match = regex.firstMatch(in: base, options: [], range: NSRange(location: 0, length: base.count)),
                  let coreRange = Range(match.range(at: 1), in: base),
                  let lastSuffixRange = Range(match.range(at: 2), in: base) else {
                continue
            }

            let core = String(base[coreRange])
            let lastSuffix = String(base[lastSuffixRange])
            let newBase = "\(core) (\(lastSuffix))"
            let uniqueBase = Self.uniqueHistoryBaseName(newBase, in: folder)

            let newSVGURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("svg")
            let oldJobURL = svgURL.deletingPathExtension().appendingPathExtension("txt")
            let newJobURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("txt")

            do {
                try FileManager.default.moveItem(at: svgURL, to: newSVGURL)
                if FileManager.default.fileExists(atPath: oldJobURL.path) {
                    try FileManager.default.moveItem(at: oldJobURL, to: newJobURL)
                }
            } catch {
                continue
            }
        }
    }

    private static func historyDisplayName(from base: String) -> String {
        let pattern = "^(.*)_(\\d{4}-\\d{2}-\\d{2})(?: \\((\\d+)\\))?$"
        if let regex = try? NSRegularExpression(pattern: pattern, options: []),
           let match = regex.firstMatch(in: base, options: [], range: NSRange(location: 0, length: base.count)),
           let nameRange = Range(match.range(at: 1), in: base),
           let dateRange = Range(match.range(at: 2), in: base) {
            let name = String(base[nameRange]).replacingOccurrences(of: "_", with: " ")
            let date = String(base[dateRange])
            var suffix = ""

            if let suffixRange = Range(match.range(at: 3), in: base) {
                suffix = " (\(String(base[suffixRange])))"
            }

            return "\(name) \(date)\(suffix)"
        }
        return base.replacingOccurrences(of: "_", with: " ")
    }
}

enum BoardUnit: String, CaseIterable, Identifiable {
    case mm = "mm"
    case cm = "cm"
    case inch = "in"
    case pt = "pt"
    case px = "px"

    var id: String { rawValue }

    var label: String { rawValue }
}

enum CutterRoute: String, CaseIterable, Identifiable {
    case ignore = "Ignorar"
    case left = "Izquierda (P0)"
    case right = "Derecha (P1)"

    var id: String { rawValue }
}

struct CutterColorRow: Identifiable {
    let id = UUID()
    var name: String
    var route: CutterRoute
    var repeatCount: Int
}

struct HistoryItem: Identifiable {
    let id = UUID()
    let name: String
    let date: Date
    let svgURL: URL
    let jobURL: URL
}
