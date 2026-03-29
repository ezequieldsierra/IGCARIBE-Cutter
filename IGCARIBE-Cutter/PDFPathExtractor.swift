import Foundation
import CoreGraphics
import AppKit

struct PDFExtractedData {
    let polylines: [ImportedSVGPolyline]
    let widthMM: CGFloat
    let heightMM: CGFloat
    let previewImage: NSImage?
}

enum PDFPathExtractor {
    static func extract(from url: URL) -> PDFExtractedData? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else {
            return nil
        }

        let mediaBox = page.getBoxRect(.mediaBox)
        let pointsToMM: CGFloat = 25.4 / 72.0
        let widthMM = mediaBox.width * pointsToMM
        let heightMM = mediaBox.height * pointsToMM

        let previewImage = renderPreviewImage(page: page)

        let extractor = PDFContentExtractor(pageBounds: mediaBox)
        extractor.parse(page: page)

        return PDFExtractedData(
            polylines: extractor.polylines,
            widthMM: widthMM,
            heightMM: heightMM,
            previewImage: previewImage
        )
    }

    private static func renderPreviewImage(page: CGPDFPage) -> NSImage? {
        let mediaBox = page.getBoxRect(.mediaBox)
        let maxSide: CGFloat = 1200
        let scale = min(maxSide / mediaBox.width, maxSide / mediaBox.height)
        let width = max(1, Int(mediaBox.width * scale))
        let height = max(1, Int(mediaBox.height * scale))

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))

        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.drawPDFPage(page)
        context.restoreGState()

        guard let cgImage = context.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }
}

private final class PDFContentExtractor {
    private struct GraphicsState {
        var ctm: CGAffineTransform = .identity
        var strokeColor: CGColor = NSColor.black.cgColor
        var fillColor: CGColor = NSColor.black.cgColor
        var lineWidth: CGFloat = 1
    }

    private enum PaintOp {
        case stroke
        case fill
        case fillStroke
        case none
    }

    private let pageBounds: CGRect
    private var stateStack: [GraphicsState]
    private var currentPath: [CGPoint] = []
    private var currentPoint: CGPoint?

    private(set) var polylines: [ImportedSVGPolyline] = []

    init(pageBounds: CGRect) {
        self.pageBounds = pageBounds
        let baseTransform = PDFContentExtractor.baseTransform(for: pageBounds)
        self.stateStack = [GraphicsState(ctm: baseTransform)]
    }

    func parse(page: CGPDFPage) {
        let contentStream = CGPDFContentStreamCreateWithPage(page)
        guard let operatorTable = CGPDFOperatorTableCreate() else { return }

        CGPDFOperatorTableSetCallback(operatorTable, "q", { _, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.pushState()
        })

        CGPDFOperatorTableSetCallback(operatorTable, "Q", { _, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.popState()
        })

        CGPDFOperatorTableSetCallback(operatorTable, "cm", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.applyTransform(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "w", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setLineWidth(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "RG", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setRGBColor(scanner: scanner, isStroke: true)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "rg", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setRGBColor(scanner: scanner, isStroke: false)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "G", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setGrayColor(scanner: scanner, isStroke: true)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "g", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setGrayColor(scanner: scanner, isStroke: false)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "K", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setCMYKColor(scanner: scanner, isStroke: true)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "k", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.setCMYKColor(scanner: scanner, isStroke: false)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "m", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.moveTo(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "l", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.lineTo(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "c", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.curveTo(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "v", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.curveToV(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "y", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.curveToY(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "h", { _, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.closePath()
        })

        CGPDFOperatorTableSetCallback(operatorTable, "re", { scanner, info in
            guard let info = info else { return }
            let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
            extractor.rect(scanner: scanner)
        })

        CGPDFOperatorTableSetCallback(operatorTable, "S", PDFContentExtractor.handleStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "s", PDFContentExtractor.handleStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "B", PDFContentExtractor.handleFillStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "B*", PDFContentExtractor.handleFillStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "b", PDFContentExtractor.handleFillStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "b*", PDFContentExtractor.handleFillStroke)
        CGPDFOperatorTableSetCallback(operatorTable, "f", PDFContentExtractor.handleFill)
        CGPDFOperatorTableSetCallback(operatorTable, "F", PDFContentExtractor.handleFill)
        CGPDFOperatorTableSetCallback(operatorTable, "f*", PDFContentExtractor.handleFill)
        CGPDFOperatorTableSetCallback(operatorTable, "n", PDFContentExtractor.handleNone)

        let info = Unmanaged.passUnretained(self).toOpaque()
        let scanner = CGPDFScannerCreate(contentStream, operatorTable, info)
        CGPDFScannerScan(scanner)
    }

    private var state: GraphicsState {
        get { stateStack.last ?? GraphicsState() }
        set { if !stateStack.isEmpty { stateStack[stateStack.count - 1] = newValue } }
    }

    private static func baseTransform(for bounds: CGRect) -> CGAffineTransform {
        var transform = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
        transform = transform.concatenating(CGAffineTransform(scaleX: 1, y: -1))
        transform = transform.concatenating(CGAffineTransform(translationX: 0, y: bounds.height))
        return transform
    }

    private static let handleStroke: CGPDFOperatorCallback = { _, info in
        guard let info = info else { return }
        let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
        extractor.finishPath(paint: .stroke)
    }

    private static let handleFill: CGPDFOperatorCallback = { _, info in
        guard let info = info else { return }
        let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
        extractor.finishPath(paint: .fill)
    }

    private static let handleFillStroke: CGPDFOperatorCallback = { _, info in
        guard let info = info else { return }
        let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
        extractor.finishPath(paint: .fillStroke)
    }

    private static let handleNone: CGPDFOperatorCallback = { _, info in
        guard let info = info else { return }
        let extractor = Unmanaged<PDFContentExtractor>.fromOpaque(info).takeUnretainedValue()
        extractor.finishPath(paint: .none)
    }

    private func pushState() {
        stateStack.append(state)
    }

    private func popState() {
        if stateStack.count > 1 { stateStack.removeLast() }
    }

    private func applyTransform(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var a: CGPDFReal = 0, b: CGPDFReal = 0, c: CGPDFReal = 0, d: CGPDFReal = 0, e: CGPDFReal = 0, f: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &f),
              CGPDFScannerPopNumber(scanner, &e),
              CGPDFScannerPopNumber(scanner, &d),
              CGPDFScannerPopNumber(scanner, &c),
              CGPDFScannerPopNumber(scanner, &b),
              CGPDFScannerPopNumber(scanner, &a) else { return }

        let transform = CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
        var s = state
        s.ctm = s.ctm.concatenating(transform)
        state = s
    }

    private func setLineWidth(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var w: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &w) else { return }
        var s = state
        s.lineWidth = CGFloat(w)
        state = s
    }

    private func setRGBColor(scanner: CGPDFScannerRef?, isStroke: Bool) {
        guard let scanner else { return }
        var b: CGPDFReal = 0, g: CGPDFReal = 0, r: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &b),
              CGPDFScannerPopNumber(scanner, &g),
              CGPDFScannerPopNumber(scanner, &r) else { return }
        let color = NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1).cgColor
        var s = state
        if isStroke { s.strokeColor = color } else { s.fillColor = color }
        state = s
    }

    private func setGrayColor(scanner: CGPDFScannerRef?, isStroke: Bool) {
        guard let scanner else { return }
        var g: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &g) else { return }
        let color = NSColor(calibratedWhite: CGFloat(g), alpha: 1).cgColor
        var s = state
        if isStroke { s.strokeColor = color } else { s.fillColor = color }
        state = s
    }

    private func moveTo(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var y: CGPDFReal = 0, x: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &y), CGPDFScannerPopNumber(scanner, &x) else { return }
        let pt = CGPoint(x: CGFloat(x), y: CGFloat(y)).applying(state.ctm)
        currentPath = [pt]
        currentPoint = pt
    }

    private func lineTo(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var y: CGPDFReal = 0, x: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &y), CGPDFScannerPopNumber(scanner, &x) else { return }
        let pt = CGPoint(x: CGFloat(x), y: CGFloat(y)).applying(state.ctm)
        if currentPath.isEmpty {
            currentPath = [pt]
        } else {
            currentPath.append(pt)
        }
        currentPoint = pt
    }

    private func curveTo(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var y3: CGPDFReal = 0, x3: CGPDFReal = 0
        var y2: CGPDFReal = 0, x2: CGPDFReal = 0
        var y1: CGPDFReal = 0, x1: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &y3),
              CGPDFScannerPopNumber(scanner, &x3),
              CGPDFScannerPopNumber(scanner, &y2),
              CGPDFScannerPopNumber(scanner, &x2),
              CGPDFScannerPopNumber(scanner, &y1),
              CGPDFScannerPopNumber(scanner, &x1) else { return }

        guard let start = currentPoint else { return }
        let p1 = CGPoint(x: CGFloat(x1), y: CGFloat(y1)).applying(state.ctm)
        let p2 = CGPoint(x: CGFloat(x2), y: CGFloat(y2)).applying(state.ctm)
        let p3 = CGPoint(x: CGFloat(x3), y: CGFloat(y3)).applying(state.ctm)
        appendCubic(from: start, c1: p1, c2: p2, to: p3)
        currentPoint = p3
    }

    private func curveToV(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var y3: CGPDFReal = 0, x3: CGPDFReal = 0
        var y2: CGPDFReal = 0, x2: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &y3),
              CGPDFScannerPopNumber(scanner, &x3),
              CGPDFScannerPopNumber(scanner, &y2),
              CGPDFScannerPopNumber(scanner, &x2) else { return }

        guard let start = currentPoint else { return }
        let p1 = start
        let p2 = CGPoint(x: CGFloat(x2), y: CGFloat(y2)).applying(state.ctm)
        let p3 = CGPoint(x: CGFloat(x3), y: CGFloat(y3)).applying(state.ctm)
        appendCubic(from: start, c1: p1, c2: p2, to: p3)
        currentPoint = p3
    }

    private func curveToY(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var y3: CGPDFReal = 0, x3: CGPDFReal = 0
        var y1: CGPDFReal = 0, x1: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &y3),
              CGPDFScannerPopNumber(scanner, &x3),
              CGPDFScannerPopNumber(scanner, &y1),
              CGPDFScannerPopNumber(scanner, &x1) else { return }

        guard let start = currentPoint else { return }
        let p1 = CGPoint(x: CGFloat(x1), y: CGFloat(y1)).applying(state.ctm)
        let p2 = p1
        let p3 = CGPoint(x: CGFloat(x3), y: CGFloat(y3)).applying(state.ctm)
        appendCubic(from: start, c1: p1, c2: p2, to: p3)
        currentPoint = p3
    }

    private func rect(scanner: CGPDFScannerRef?) {
        guard let scanner else { return }
        var h: CGPDFReal = 0, w: CGPDFReal = 0, y: CGPDFReal = 0, x: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &h),
              CGPDFScannerPopNumber(scanner, &w),
              CGPDFScannerPopNumber(scanner, &y),
              CGPDFScannerPopNumber(scanner, &x) else { return }

        let p0 = CGPoint(x: CGFloat(x), y: CGFloat(y)).applying(state.ctm)
        let p1 = CGPoint(x: CGFloat(x + w), y: CGFloat(y)).applying(state.ctm)
        let p2 = CGPoint(x: CGFloat(x + w), y: CGFloat(y + h)).applying(state.ctm)
        let p3 = CGPoint(x: CGFloat(x), y: CGFloat(y + h)).applying(state.ctm)
        currentPath = [p0, p1, p2, p3, p0]
        currentPoint = p0
    }

    private func closePath() {
        if let first = currentPath.first {
            currentPath.append(first)
        }
    }

    private func finishPath(paint: PaintOp) {
        guard currentPath.count >= 2 else {
            currentPath = []
            return
        }

        let color: CGColor
        switch paint {
        case .stroke:
            color = state.strokeColor
        case .fill:
            color = state.fillColor
        case .fillStroke:
            color = state.lineWidth > 0 ? state.strokeColor : state.fillColor
        case .none:
            currentPath = []
            return
        }

        let colorName = colorName(from: color)
        polylines.append(ImportedSVGPolyline(colorName: colorName, points: currentPath))
        currentPath = []
    }

    private func appendCubic(from start: CGPoint, c1: CGPoint, c2: CGPoint, to end: CGPoint) {
        let segments = 24
        if currentPath.isEmpty {
            currentPath = [start]
        }
        for i in 1...segments {
            let t = CGFloat(i) / CGFloat(segments)
            let mt = 1 - t
            let point = CGPoint(
                x: mt * mt * mt * start.x + 3 * mt * mt * t * c1.x + 3 * mt * t * t * c2.x + t * t * t * end.x,
                y: mt * mt * mt * start.y + 3 * mt * mt * t * c1.y + 3 * mt * t * t * c2.y + t * t * t * end.y
            )
            currentPath.append(point)
        }
    }

    private func setCMYKColor(scanner: CGPDFScannerRef?, isStroke: Bool) {
        guard let scanner else { return }
        var k: CGPDFReal = 0, y: CGPDFReal = 0, m: CGPDFReal = 0, c: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &k),
              CGPDFScannerPopNumber(scanner, &y),
              CGPDFScannerPopNumber(scanner, &m),
              CGPDFScannerPopNumber(scanner, &c) else { return }
        let color = NSColor(deviceCyan: CGFloat(c), magenta: CGFloat(m), yellow: CGFloat(y), black: CGFloat(k), alpha: 1).cgColor
        var s = state
        if isStroke { s.strokeColor = color } else { s.fillColor = color }
        state = s
    }

    private func colorName(from color: CGColor) -> String {
        let converted = NSColor(cgColor: color) ?? .black
        let srgb = converted.usingColorSpace(.sRGB) ?? converted
        let r = Int((srgb.redComponent * 255).rounded())
        let g = Int((srgb.greenComponent * 255).rounded())
        let b = Int((srgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
