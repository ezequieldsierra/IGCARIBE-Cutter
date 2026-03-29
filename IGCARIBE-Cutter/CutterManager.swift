import Foundation
import SwiftUI
import Combine
import Darwin
import AppKit

final class CutterManager: ObservableObject {
    static let shared = CutterManager()

    @Published var status: String = "Listo."
    @Published var detectedColors: [CutterColorRow] = []
    @Published var previewPolylines: [PreviewPolyline] = []
    @Published var previewImage: NSImage?
    @Published var alertMessage: String?
    @Published var historyItems: [HistoryItem] = []
    @Published var lastImportedSVGURL: URL?
    @Published var lastImportedDisplayName: String?
    @Published var lastImportedIsPDF: Bool = false

    @AppStorage("cutter_ip") var host: String = "192.168.30.200"
    @AppStorage("cutter_port") var portString: String = "8080"

    @AppStorage("blade_offset") var bladeOffset: String = "0.35"
    @AppStorage("overcut") var overcut: String = "0.40"
    @AppStorage("turn_knife") var turnKnife: String = "1.00"
    @AppStorage("segment_value") var segment: String = "1"

    @AppStorage("board_width_mm") var boardWidthString: String = "900"
    @AppStorage("board_height_mm") var boardHeightString: String = "600"
    @AppStorage("board_unit") private var boardUnitRaw: String = BoardUnit.mm.rawValue

    private var selectionWatcherFD: Int32 = -1
    private var selectionWatcherSource: DispatchSourceFileSystemObject?
    private var selectionReloadWorkItem: DispatchWorkItem?
    private var selectionPollTimer: DispatchSourceTimer?
    private var lastSelectionSignature: String?
    private let rotateNinetyDegrees = true

    private init() {
        refreshHistory()
        startWatchingSelectionFolder()
        startPollingSelectionFile()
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
                    self.detectedColors = colorRows
                    self.previewPolylines = preview
                    self.previewImage = nil
                    let displayName = self.readDisplayName(from: url) ?? url.lastPathComponent
                    self.status = "SVG importado: \(displayName)"
                    self.lastImportedSVGURL = url
                    self.lastImportedDisplayName = displayName
                    self.lastImportedIsPDF = false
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
                self.lastImportedIsPDF = false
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

    func importExternalPDF(url: URL) {
        let baseFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter")

        guard let baseFolder else { return }

        let historyFolder = baseFolder.appendingPathComponent("History")
        let displayBase = url.deletingPathExtension().lastPathComponent
        let dateStamp = Self.historyDateStamp()
        let baseName = "\(displayBase)_\(dateStamp)"
        let uniqueName = Self.uniqueHistoryBaseName(Self.stripTrailingSuffix(baseName), in: historyFolder)

        let currentURL = baseFolder.appendingPathComponent("igcutter_current_selection.pdf")
        let nameURL = baseFolder.appendingPathComponent("igcutter_current_selection_name.txt")
        let historyPDFURL = historyFolder.appendingPathComponent(uniqueName).appendingPathExtension("pdf")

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
            try FileManager.default.copyItem(at: url, to: historyPDFURL)
            try uniqueName.write(to: nameURL, atomically: true, encoding: .utf8)

            DispatchQueue.main.async {
                self.lastImportedDisplayName = uniqueName
                self.lastImportedSVGURL = currentURL
                self.lastImportedIsPDF = true
                self.refreshHistory()
                self.importPDF(from: currentURL, displayName: uniqueName)
                self.status = "PDF importado (solo vista previa): \(uniqueName)"
            }
        } catch {
            DispatchQueue.main.async {
                self.status = "No se pudo cargar el archivo: \(error.localizedDescription)"
            }
        }
    }
    
    func refreshSelectionPlaceholder() {
        if let latest = latestHistoryFileURL() {
            importHistoryFile(latest)
            return
        }

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter")

        let svgPath = base?.appendingPathComponent("igcutter_current_selection.svg").path ?? ""
        let pdfPath = base?.appendingPathComponent("igcutter_current_selection.pdf").path ?? ""

        if FileManager.default.fileExists(atPath: svgPath) {
            importSVG(from: URL(fileURLWithPath: svgPath))
            return
        }

        if FileManager.default.fileExists(atPath: pdfPath) {
            importPDF(from: URL(fileURLWithPath: pdfPath), displayName: nil)
            return
        }

        updateStatus("No se encontró archivo en Application Support")
    }

    func importLatestAvailableSVG() {
        if let latest = latestHistoryFileURL() {
            importHistoryFile(latest)
            return
        }

        refreshSelectionPlaceholder()
    }

    private func importHistoryFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            importPDF(from: url, displayName: readDisplayName(from: url))
        } else {
            importSVG(from: url)
        }
    }

    private func importPDF(from url: URL, displayName: String?) {
        guard let extracted = PDFPathExtractor.extract(from: url) else {
            updateStatus("No se pudo leer el PDF")
            return
        }

        let name = displayName ?? url.deletingPathExtension().lastPathComponent
        let colorRows = Array(Set(extracted.polylines.map { $0.colorName })).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }.map { CutterColorRow(name: $0, route: Self.defaultRoute(for: $0), repeatCount: 1) }

        let routeMap = Dictionary(uniqueKeysWithValues: colorRows.map { ($0.name, $0.route) })
        let preview = extracted.polylines.map { poly -> PreviewPolyline in
            let route = routeMap[poly.colorName] ?? .ignore
            return PreviewPolyline(route: route, colorName: poly.colorName, points: poly.points)
        }

        let hasGeometry = !preview.isEmpty

        DispatchQueue.main.async {
            self.boardWidthString = Self.formatNumber(extracted.widthMM)
            self.boardHeightString = Self.formatNumber(extracted.heightMM)
            self.detectedColors = hasGeometry ? colorRows : []
            self.previewPolylines = preview
            self.previewImage = extracted.previewImage
            self.lastImportedSVGURL = url
            self.lastImportedDisplayName = name
            self.lastImportedIsPDF = !hasGeometry
            if hasGeometry {
                self.status = "PDF importado: \(name)"
            } else {
                self.status = "PDF importado (solo vista previa): \(name)"
            }
        }
    }
    
    func previewJob() {
        if effectivePreviewPolylines().isEmpty {
            if previewImage != nil {
                updateStatus("PDF cargado en vista previa")
            } else {
                updateStatus("No hay geometría importada")
            }
        } else {
            updateStatus("Vista previa lista")
        }
    }

    func clearImportedData() {
        DispatchQueue.main.async {
            self.detectedColors = []
            self.previewPolylines = []
            self.previewImage = nil
            self.lastImportedSVGURL = nil
            self.lastImportedDisplayName = nil
            self.lastImportedIsPDF = false
            self.status = "Limpio"
        }
    }

    private func startWatchingSelectionFolder() {
        guard selectionWatcherSource == nil else { return }
        guard let baseFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter") else { return }

        if !FileManager.default.fileExists(atPath: baseFolder.path) {
            try? FileManager.default.createDirectory(at: baseFolder, withIntermediateDirectories: true)
        }

        selectionWatcherFD = open(baseFolder.path, O_EVTONLY)
        guard selectionWatcherFD >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: selectionWatcherFD,
            eventMask: [.write, .rename, .delete, .attrib, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            self?.scheduleSelectionReload()
        }

        source.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.selectionWatcherFD >= 0 {
                close(self.selectionWatcherFD)
            }
            self.selectionWatcherFD = -1
        }

        selectionWatcherSource = source
        source.resume()
    }

    private func scheduleSelectionReload() {
        selectionReloadWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.refreshSelectionPlaceholderIfChanged()
        }
        selectionReloadWorkItem = workItem
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    private func startPollingSelectionFile() {
        guard selectionPollTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            self?.refreshSelectionPlaceholderIfChanged()
        }
        selectionPollTimer = timer
        timer.resume()
    }

    private func refreshSelectionPlaceholderIfChanged() {
        if let latest = latestHistoryFileURL() {
            if latest.path != lastImportedSVGURL?.path {
                importHistoryFile(latest)
                lastSelectionSignature = selectionSignature()
                return
            }
        }

        let signature = selectionSignature()
        guard signature != lastSelectionSignature else { return }
        lastSelectionSignature = signature
        refreshSelectionPlaceholder()
    }

    private func selectionSignature() -> String? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("IGCARIBE Send to Cutter") else { return nil }

        let svgURL = base.appendingPathComponent("igcutter_current_selection.svg")
        let pdfURL = base.appendingPathComponent("igcutter_current_selection.pdf")
        let nameURL = base.appendingPathComponent("igcutter_current_selection_name.txt")

        let urls = [svgURL, pdfURL, nameURL]
        var parts: [String] = []

        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let mtime = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            parts.append("\(url.lastPathComponent):\(mtime):\(size)")
        }

        return parts.isEmpty ? nil : parts.joined(separator: "|")
    }

    func updateRoute(for colorName: String, route: CutterRoute) {
        if let idx = detectedColors.firstIndex(where: { $0.name == colorName }) {
            if detectedColors[idx].route == .marks {
                return
            }
            detectedColors[idx].route = route
        }

        for i in previewPolylines.indices {
            if previewPolylines[i].colorName == colorName {
                if previewPolylines[i].route == .marks { continue }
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

    func moveDetectedColors(from source: IndexSet, to destination: Int) {
        var updated = detectedColors
        updated.move(fromOffsets: source, toOffset: destination)
        detectedColors = updated
    }

    func sendImportedJob() {
        let polylines = makeCutterPolylinesFromImportedData()

        guard !polylines.isEmpty else {
            if previewImage != nil {
                updateStatus("PDF solo vista previa")
                alertMessage = "El PDF se carga solo como vista previa. Convierte el PDF a SVG para enviar a la cortadora."
            } else {
                updateStatus("No hay geometría válida para enviar")
                alertMessage = "No hay rutas seleccionadas. Asigna al menos un color a Izquierda (P0) o Derecha (P1) antes de enviar."
            }
            return
        }

        let hasMarks = detectedColors.contains { $0.route == .marks }
        let config = jobConfigForCurrentBoard(cameraMode: hasMarks)
        let job = JobBuilder.makeJob(polylines: polylines, config: config, cameraMode: hasMarks)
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
        previewPolylines.filter { $0.route != .ignore && $0.route != .marks && $0.points.count >= 2 }
    }

    private func orderedPreviewPolylines() -> [PreviewPolyline] {
        let order = Dictionary(uniqueKeysWithValues: detectedColors.enumerated().map { ($0.element.name, $0.offset) })
        return effectivePreviewPolylines().sorted {
            (order[$0.colorName] ?? Int.max) < (order[$1.colorName] ?? Int.max)
        }
    }

    private func makeCutterPolylinesFromImportedData() -> [CutterPolyline] {
        let scale: CGFloat = 40.0
        let hasMarks = detectedColors.contains { $0.route == .marks }
        let bounds = hasMarks
            ? boundsForPolylines(routes: [.left, .right, .marks])
            : boundsForPolylines(routes: [.left, .right])

        let repeatsMap = Dictionary(
            uniqueKeysWithValues: detectedColors.map { ($0.name, $0.repeatCount) }
        )

        let cutPolylines = orderedPreviewPolylines()

        // En modo cámara no enviamos las marcas en la geometría de corte.
        // Solo se usan para calcular FSIZE/TB26 y el orden de lectura lo maneja la cortadora.
        let orderedPolylines = cutPolylines

        return orderedPolylines.flatMap { poly -> [CutterPolyline] in
            guard let first = poly.points.first else { return [] }
            guard let bounds else { return [] }

            var commands: [CutterPathCommand] = []

            let firstMapped = mapToCutterCoordinates(point: first, bounds: bounds, cameraMode: hasMarks)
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
                    poly.route == .marks ? .move : .draw,
                    CutterPoint(
                        Int((firstMapped.x * scale).rounded()),
                        Int((firstMapped.y * scale).rounded())
                    )
                )
            )

            for point in poly.points.dropFirst() {
                let mapped = mapToCutterCoordinates(point: point, bounds: bounds, cameraMode: hasMarks)
                commands.append(
                    CutterPathCommand(
                        poly.route == .marks ? .move : .draw,
                        CutterPoint(
                            Int((mapped.x * scale).rounded()),
                            Int((mapped.y * scale).rounded())
                        )
                    )
                )
            }

            let repeatCount = poly.route == .marks ? 1 : max(repeatsMap[poly.colorName] ?? 1, 1)
            return (0..<repeatCount).map { _ in
                CutterPolyline(route: poly.route, commands: commands)
            }
        }
    }

    private func mapToCutterCoordinates(point: CGPoint, bounds: PolylineBounds, cameraMode: Bool) -> CGPoint {
        let localX = point.x - bounds.minX
        let localY = bounds.maxY - point.y

        if rotateNinetyDegrees {
            // X' = Y, Y' = W - X
            let rotatedX = localY
            let rotatedY = bounds.width - localX
            return CGPoint(x: rotatedX, y: rotatedY)
        }

        return CGPoint(x: localX, y: localY)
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

    private func jobConfigForCurrentBoard(cameraMode: Bool) -> CutterJobConfig {
        guard cameraMode else { return CutterJobConfig.standard }

        let allBounds = boundsForPolylines(routes: [.left, .right, .marks])
        guard let allBounds else { return CutterJobConfig.standard }

        // FSIZE usa el bbox global (arte + marks) trasladado a positivo.
        let baseWidth = Int((allBounds.width * Self.cutterScale).rounded())
        let baseHeight = Int((allBounds.height * Self.cutterScale).rounded())
        let fsizeWidth = rotateNinetyDegrees ? baseHeight : baseWidth
        let fsizeHeight = rotateNinetyDegrees ? baseWidth : baseHeight

        // Margen fijo del driver para modo cámara.
        let marginX = 400
        let marginY = 400

        let cmd32Width = fsizeWidth + marginX * 2
        let cmd32Height = fsizeHeight + marginY * 2

        var config = CutterJobConfig.standard
        config.fsizeWidth = max(fsizeWidth, 1)
        config.fsizeHeight = max(fsizeHeight, 1)
        config.cmd32Width = max(cmd32Width, 1)
        config.cmd32Height = max(cmd32Height, 1)
        config.cmd32MarginX = marginX
        config.cmd32MarginY = marginY
        return config
    }

    private struct PolylineBounds {
        let minX: CGFloat
        let minY: CGFloat
        let maxX: CGFloat
        let maxY: CGFloat

        var width: CGFloat { maxX - minX }
        var height: CGFloat { maxY - minY }
    }

    private func boundsForPolylines(routes: [CutterRoute]) -> PolylineBounds? {
        let allowed = Set(routes)
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        var found = false
        for poly in previewPolylines where allowed.contains(poly.route) {
            for point in poly.points {
                minX = min(minX, point.x)
                minY = min(minY, point.y)
                maxX = max(maxX, point.x)
                maxY = max(maxY, point.y)
                found = true
            }
        }

        guard found else { return nil }
        return PolylineBounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private func orderedMarks(_ marks: [PreviewPolyline], bounds: PolylineBounds?, cameraMode: Bool) -> [PreviewPolyline] {
        guard marks.count > 1, let bounds else { return marks }

        let mappedCenters: [(PreviewPolyline, CGPoint)] = marks.map { poly in
            let center = polylineCenter(poly)
            let mapped = mapToCutterCoordinates(point: center, bounds: bounds, cameraMode: cameraMode)
            return (poly, mapped)
        }

        let minY = mappedCenters.map { $0.1.y }.min() ?? 0
        let maxY = mappedCenters.map { $0.1.y }.max() ?? 0
        let midY = (minY + maxY) / 2

        let sorted = mappedCenters.sorted { lhs, rhs in
            let l = lhs.1
            let r = rhs.1

            let lBottom = l.y <= midY
            let rBottom = r.y <= midY

            if lBottom != rBottom {
                return lBottom
            }

            if lBottom {
                return l.x > r.x
            }

            return l.x < r.x
        }

        return sorted.map { $0.0 }
    }

    private func polylineCenter(_ polyline: PreviewPolyline) -> CGPoint {
        guard let first = polyline.points.first else { return .zero }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y

        for point in polyline.points.dropFirst() {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }

        return CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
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
        let key = colorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if key == "#000000" || key == "#000" || key.contains("mark") || key.contains("registration") {
            return .marks
        }

        if key.contains("crease") || key.contains("hend") || key.contains("score") || key.contains("fold") {
            return .right
        }

        if key.contains("cut") || key.contains("contour") || key.contains("perf") || key.contains("kiss") {
            return .left
        }

        return .ignore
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
            for fileURL in files {
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "svg" || ext == "pdf" else { continue }

                let base = fileURL.deletingPathExtension().lastPathComponent
                let jobURL = ext == "svg" ? fileURL.deletingPathExtension().appendingPathExtension("txt") : nil
                let date = (try? fileURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let name = Self.historyDisplayName(from: base)
                let kind: HistoryFileKind = ext == "pdf" ? .pdf : .svg

                items.append(
                    HistoryItem(
                        name: name,
                        date: date,
                        fileURL: fileURL,
                        fileKind: kind,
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

    private func latestHistoryFileURL() -> URL? {
        let folder = historyFolderURL()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let supported = files.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "svg" || ext == "pdf"
        }
        let sorted = supported.sorted { lhs, rhs in
            let v0 = try? lhs.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let v1 = try? rhs.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let d0 = v0?.contentModificationDate ?? v0?.creationDate ?? Date.distantPast
            let d1 = v1?.contentModificationDate ?? v1?.creationDate ?? Date.distantPast
            if d0 != d1 {
                return d0 > d1
            }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }

        return sorted.first
    }

    func loadHistoryItem(_ item: HistoryItem) {
        importHistoryFile(item.fileURL)
    }

    private func saveHistory(job: String) {
        guard let sourceURL = lastImportedSVGURL, lastImportedIsPDF == false else { return }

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
            || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).appendingPathExtension("pdf").path)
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

        let legacyFiles = files.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "svg" || ext == "pdf"
        }
        guard !legacyFiles.isEmpty else { return }

        let legacyPattern = "^(\\d{8})_(\\d{6})_(.*)$"
        let regex = try? NSRegularExpression(pattern: legacyPattern, options: [])

        for svgURL in legacyFiles {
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

            let ext = svgURL.pathExtension.lowercased()
            let newFileURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension(ext)
            let oldJobURL = svgURL.deletingPathExtension().appendingPathExtension("txt")
            let newJobURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("txt")

            do {
                try FileManager.default.moveItem(at: svgURL, to: newFileURL)
                if ext == "svg", FileManager.default.fileExists(atPath: oldJobURL.path) {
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

        let historyFiles = files.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "svg" || ext == "pdf"
        }
        guard !historyFiles.isEmpty else { return }

        let pattern = "^(.*) \\(\\d+\\) \\((\\d+)\\)$"
        let regex = try? NSRegularExpression(pattern: pattern, options: [])

        for svgURL in historyFiles {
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

            let ext = svgURL.pathExtension.lowercased()
            let newFileURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension(ext)
            let oldJobURL = svgURL.deletingPathExtension().appendingPathExtension("txt")
            let newJobURL = folder.appendingPathComponent(uniqueBase).appendingPathExtension("txt")

            do {
                try FileManager.default.moveItem(at: svgURL, to: newFileURL)
                if ext == "svg", FileManager.default.fileExists(atPath: oldJobURL.path) {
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
    case marks = "Marcas de lectura"

    var id: String { rawValue }
}

struct CutterColorRow: Identifiable {
    let id = UUID()
    var name: String
    var route: CutterRoute
    var repeatCount: Int
}

enum HistoryFileKind: String {
    case svg
    case pdf
}

struct HistoryItem: Identifiable {
    let id = UUID()
    let name: String
    let date: Date
    let fileURL: URL
    let fileKind: HistoryFileKind
    let jobURL: URL?
}
