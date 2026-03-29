import Foundation
import SwiftUI

struct ImportedSVGPolyline {
    var colorName: String
    var points: [CGPoint]
}

struct ImportedSVGData {
    var boardWidth: CGFloat
    var boardHeight: CGFloat
    var colors: [String]
    var polylines: [ImportedSVGPolyline]
}

enum SVGImportError: LocalizedError {
    case unreadableFile
    case invalidSVG(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "No se pudo leer el archivo SVG"
        case .invalidSVG(let message):
            return "SVG inválido: \(message)"
        }
    }
}

enum SVGImportManager {
    static func load(from url: URL) throws -> ImportedSVGData {
        guard let data = try? Data(contentsOf: url) else {
            throw SVGImportError.unreadableFile
        }

        let parserDelegate = SVGXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = parserDelegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let ok = parser.parse()

        if !ok {
            let message = parser.parserError?.localizedDescription ?? "Unknown XML parser error"
            print("SVG XML PARSER ERROR:", message)
            print("SVG XML PARSER LINE:", parser.lineNumber, "COLUMN:", parser.columnNumber)
            throw SVGImportError.invalidSVG(message)
        }

        let width: CGFloat
        let height: CGFloat

        if let w = parserDelegate.width, let h = parserDelegate.height {
            width = w
            height = h
        } else if let vbW = parserDelegate.viewBoxWidth, let vbH = parserDelegate.viewBoxHeight {
            // Illustrator exports viewBox in points when width/height are missing.
            // Convert points -> mm so the board matches the real size.
            let pointsToMM: CGFloat = 25.4 / 72.0
            width = vbW * pointsToMM
            height = vbH * pointsToMM
        } else {
            width = 900
            height = 600
        }

        let scaledPolylines = applyViewBoxScalingIfNeeded(
            polylines: parserDelegate.polylines,
            width: width,
            height: height,
            viewBoxWidth: parserDelegate.viewBoxWidth,
            viewBoxHeight: parserDelegate.viewBoxHeight
        )

        let colors = Array(Set(scaledPolylines.map { $0.colorName })).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }

        print("SVG IMPORT OK - polylines:", scaledPolylines.count, "colors:", colors.count)

        print("SVG DEBUG -> width:", width, "height:", height, "polylines:", scaledPolylines.count, "colors:", colors.count)
        
        return ImportedSVGData(
            boardWidth: max(width, 1),
            boardHeight: max(height, 1),
            colors: colors,
            polylines: scaledPolylines
        )
    }

    private static func applyViewBoxScalingIfNeeded(
        polylines: [ImportedSVGPolyline],
        width: CGFloat,
        height: CGFloat,
        viewBoxWidth: CGFloat?,
        viewBoxHeight: CGFloat?
    ) -> [ImportedSVGPolyline] {
        guard let vbW = viewBoxWidth, let vbH = viewBoxHeight, vbW > 0, vbH > 0 else {
            return polylines
        }

        let scaleX = width / vbW
        let scaleY = height / vbH

        if abs(scaleX - 1) < 0.0001 && abs(scaleY - 1) < 0.0001 {
            return polylines
        }

        return polylines.map { poly in
            let scaledPoints = poly.points.map { point in
                CGPoint(x: point.x * scaleX, y: point.y * scaleY)
            }
            return ImportedSVGPolyline(colorName: poly.colorName, points: scaledPoints)
        }
    }
}

final class SVGXMLParserDelegate: NSObject, XMLParserDelegate {
    var width: CGFloat?
    var height: CGFloat?
    var viewBoxWidth: CGFloat?
    var viewBoxHeight: CGFloat?
    var polylines: [ImportedSVGPolyline] = []

    private var inheritedStack: [[String: String]] = [[:]]
    private var transformStack: [CGAffineTransform] = [.identity]
    private var classStyles: [String: [String: String]] = [:]
    private var isInStyleBlock = false
    private var styleBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String : String] = [:]
    ) {
        let name = elementName.lowercased()
        let merged = mergedAttributes(with: attributeDict)

        if name == "style" {
            isInStyleBlock = true
            styleBuffer = ""
            return
        }

        if name == "svg" {
            if let w = merged["width"] {
                width = parseLength(w)
            }
            if let h = merged["height"] {
                height = parseLength(h)
            }
            if let vb = merged["viewBox"] ?? merged["viewbox"] {
                let parts = vb
                    .replacingOccurrences(of: ",", with: " ")
                    .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                    .compactMap { Double($0) }

                if parts.count == 4 {
                    viewBoxWidth = CGFloat(parts[2])
                    viewBoxHeight = CGFloat(parts[3])
                }
            }

            inheritedStack.append(merged)
            let nextTransform = currentTransform(with: merged)
            transformStack.append(nextTransform)
            return
        }

        if name == "g" {
            inheritedStack.append(merged)
            let nextTransform = currentTransform(with: merged)
            transformStack.append(nextTransform)
            return
        }

        guard isStrokeVisible(merged) else { return }

        let colorName = strokeName(from: merged)
        let currentTransform = transformStack.last ?? .identity

        switch name {
        case "circle":
            if let cx = parseDouble(merged["cx"]),
               let cy = parseDouble(merged["cy"]),
               let r = parseDouble(merged["r"]) {
                let points = sampleEllipse(center: CGPoint(x: cx, y: cy), rx: r, ry: r)
                appendPolyline(colorName: colorName, points: points, transform: currentTransform)
            }

        case "ellipse":
            if let cx = parseDouble(merged["cx"]),
               let cy = parseDouble(merged["cy"]),
               let rx = parseDouble(merged["rx"]),
               let ry = parseDouble(merged["ry"]) {
                let points = sampleEllipse(center: CGPoint(x: cx, y: cy), rx: rx, ry: ry)
                appendPolyline(colorName: colorName, points: points, transform: currentTransform)
            }

        case "line":
            if let x1 = parseDouble(merged["x1"]),
               let y1 = parseDouble(merged["y1"]),
               let x2 = parseDouble(merged["x2"]),
               let y2 = parseDouble(merged["y2"]) {
                appendPolyline(
                    colorName: colorName,
                    points: [
                        CGPoint(x: x1, y: y1),
                        CGPoint(x: x2, y: y2)
                    ],
                    transform: currentTransform
                )
            }

        case "polyline":
            if let points = parsePoints(merged["points"]), points.count >= 2 {
                appendPolyline(colorName: colorName, points: points, transform: currentTransform)
            }

        case "polygon":
            if var points = parsePoints(merged["points"]), points.count >= 2 {
                if let first = points.first, let last = points.last, !samePoint(first, last) {
                    points.append(first)
                }
                appendPolyline(colorName: colorName, points: points, transform: currentTransform)
            }

        case "rect":
            let x = parseDouble(merged["x"]) ?? 0
            let y = parseDouble(merged["y"]) ?? 0

            if let w = parseDouble(merged["width"]),
               let h = parseDouble(merged["height"]) {
                let pts = [
                    CGPoint(x: x, y: y),
                    CGPoint(x: x + w, y: y),
                    CGPoint(x: x + w, y: y + h),
                    CGPoint(x: x, y: y + h),
                    CGPoint(x: x, y: y)
                ]
                appendPolyline(colorName: colorName, points: pts, transform: currentTransform)
            }

        case "path":
            if let d = merged["d"] {
                let points = parsePath(d)
                if points.count >= 2 {
                    appendPolyline(colorName: colorName, points: points, transform: currentTransform)
                }
            }

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isInStyleBlock {
            styleBuffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()

        if name == "style" {
            isInStyleBlock = false
            mergeClassStyles(from: styleBuffer)
            styleBuffer = ""
            return
        }

        if name == "g" || name == "svg" {
            if !inheritedStack.isEmpty {
                inheritedStack.removeLast()
            }
            if !transformStack.isEmpty {
                transformStack.removeLast()
            }
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        print("SVG DELEGATE PARSE ERROR:", parseError.localizedDescription)
        print("SVG DELEGATE PARSE ERROR LINE:", parser.lineNumber, "COLUMN:", parser.columnNumber)
    }

    private func appendPolyline(colorName: String, points: [CGPoint], transform: CGAffineTransform = .identity) {
        guard points.count >= 2 else { return }
        let transformed = points.map { $0.applying(transform) }
        polylines.append(
            ImportedSVGPolyline(
                colorName: colorName,
                points: transformed
            )
        )
    }

    private func mergedAttributes(with attrs: [String: String]) -> [String: String] {
        var result = inheritedStack.last ?? [:]

        if let inheritedStyle = result["style"] {
            let map = parseStyleMap(inheritedStyle)
            for (k, v) in map where result[k] == nil {
                result[k] = v
            }
        }

        if let classValue = attrs["class"] {
            let classes = classValue
                .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .map { String($0) }
            for cls in classes {
                if let styleMap = classStyles[cls] {
                    for (k, v) in styleMap where result[k] == nil {
                        result[k] = v
                    }
                }
            }
        }

        for (k, v) in attrs {
            result[k] = v
        }

        if let style = attrs["style"] {
            let styleMap = parseStyleMap(style)
            for (k, v) in styleMap {
                result[k] = v
            }
        }

        return result
    }

    private func mergeClassStyles(from raw: String) {
        let chunks = raw.split(separator: "}")
        for chunk in chunks {
            let parts = chunk.split(separator: "{", maxSplits: 1)
            guard parts.count == 2 else { continue }

            let selectors = parts[0]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let body = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let styleMap = parseStyleMap(body)

            for selector in selectors {
                if selector.hasPrefix(".") {
                    let cls = String(selector.dropFirst())
                    if var existing = classStyles[cls] {
                        for (k, v) in styleMap {
                            existing[k] = v
                        }
                        classStyles[cls] = existing
                    } else {
                        classStyles[cls] = styleMap
                    }
                }
            }
        }
    }

    private func parseLength(_ value: String) -> CGFloat? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()

        let numberPart = lower
            .replacingOccurrences(of: "mm", with: "")
            .replacingOccurrences(of: "px", with: "")
            .replacingOccurrences(of: "pt", with: "")
            .replacingOccurrences(of: "cm", with: "")
            .replacingOccurrences(of: "in", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let d = Double(numberPart) else { return nil }

        if lower.hasSuffix("cm") {
            return CGFloat(d * 10)
        }
        if lower.hasSuffix("in") {
            return CGFloat(d * 25.4)
        }
        if lower.hasSuffix("pt") {
            return CGFloat(d * 25.4 / 72.0)
        }
        if lower.hasSuffix("px") {
            return CGFloat(d * 25.4 / 96.0)
        }
        return CGFloat(d)
    }

    private func parseDouble(_ value: String?) -> CGFloat? {
        guard let value else { return nil }

        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "mm", with: "")
            .replacingOccurrences(of: "px", with: "")
            .replacingOccurrences(of: "pt", with: "")
            .replacingOccurrences(of: "cm", with: "")
            .replacingOccurrences(of: "in", with: "")

        guard let d = Double(cleaned) else { return nil }
        return CGFloat(d)
    }

    private func parsePoints(_ raw: String?) -> [CGPoint]? {
        guard let raw else { return nil }

        let normalized = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: ",", with: " ")

        let nums = normalized
            .split(whereSeparator: { $0 == " " })
            .compactMap { Double($0) }

        guard nums.count >= 4 else { return nil }

        var points: [CGPoint] = []
        var i = 0
        while i + 1 < nums.count {
            points.append(CGPoint(x: nums[i], y: nums[i + 1]))
            i += 2
        }
        return points
    }

    private func samePoint(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001
    }

    private func sampleEllipse(center: CGPoint, rx: CGFloat, ry: CGFloat, segments: Int = 72) -> [CGPoint] {
        guard rx > 0, ry > 0, segments >= 8 else { return [] }
        var points: [CGPoint] = []
        for i in 0...segments {
            let t = (CGFloat(i) / CGFloat(segments)) * 2 * .pi
            let x = center.x + cos(t) * rx
            let y = center.y + sin(t) * ry
            points.append(CGPoint(x: x, y: y))
        }
        return points
    }

    private func isStrokeVisible(_ attrs: [String: String]) -> Bool {
        let stroke = (attrs["stroke"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fill = (attrs["fill"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let display = (attrs["display"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibility = (attrs["visibility"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if display == "none" || visibility == "hidden" {
            return false
        }

        let hasStroke = !(stroke.isEmpty || stroke == "none")
        let hasFill = !(fill.isEmpty || fill == "none")

        // Si ambos están explícitamente en "none", no dibujar.
        if stroke == "none" && fill == "none" {
            return false
        }

        if hasStroke {
            if let opacity = Double((attrs["stroke-opacity"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)),
               opacity <= 0 {
                return false
            }
        }

        if hasFill {
            if let opacity = Double((attrs["fill-opacity"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)),
               opacity <= 0 {
                return false
            }
        }

        // Si no hay stroke/fill en atributos, aún podría venir por clases CSS.
        return true
    }

    private func strokeName(from attrs: [String: String]) -> String {
        if let stroke = attrs["stroke"], !stroke.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if stroke.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "none" {
                return stroke
            }
        }

        if let fill = attrs["fill"], !fill.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if fill.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "none" {
                return fill
            }
        }

        if let id = attrs["id"], !id.isEmpty {
            return id
        }

        if let cls = attrs["class"], !cls.isEmpty {
            return cls
        }

        return "Unassigned"
    }

    private func parseStyleMap(_ style: String) -> [String: String] {
        var map: [String: String] = [:]
        let parts = style.split(separator: ";")
        for part in parts {
            let pair = part.split(separator: ":", maxSplits: 1)
            if pair.count == 2 {
                let k = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let v = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                map[k] = v
            }
        }
        return map
    }

    private func currentTransform(with attrs: [String: String]) -> CGAffineTransform {
        let parent = transformStack.last ?? .identity
        guard let raw = attrs["transform"], !raw.isEmpty else { return parent }
        return parent.concatenating(parseTransform(raw))
    }

    private func parseTransform(_ raw: String) -> CGAffineTransform {
        var transform = CGAffineTransform.identity
        var i = raw.startIndex

        func skipSeparators() {
            while i < raw.endIndex {
                let c = raw[i]
                if c == " " || c == "," || c == "\n" || c == "\t" || c == "\r" {
                    i = raw.index(after: i)
                } else {
                    break
                }
            }
        }

        func readName() -> String? {
            skipSeparators()
            let start = i
            while i < raw.endIndex, raw[i].isLetter {
                i = raw.index(after: i)
            }
            if start == i { return nil }
            return String(raw[start..<i])
        }

        func readNumbers() -> [CGFloat] {
            skipSeparators()
            guard i < raw.endIndex, raw[i] == "(" else { return [] }
            i = raw.index(after: i)
            var nums: [CGFloat] = []
            var buf = ""

            func flush() {
                if let value = Double(buf.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    nums.append(CGFloat(value))
                }
                buf = ""
            }

            while i < raw.endIndex {
                let c = raw[i]
                if c == ")" {
                    flush()
                    i = raw.index(after: i)
                    break
                }
                if c == "," || c == " " || c == "\n" || c == "\t" || c == "\r" {
                    flush()
                    i = raw.index(after: i)
                    continue
                }
                buf.append(c)
                i = raw.index(after: i)
            }
            return nums
        }

        while i < raw.endIndex {
            guard let name = readName() else { break }
            let nums = readNumbers()

            switch name.lowercased() {
            case "translate":
                let tx = nums.count > 0 ? nums[0] : 0
                let ty = nums.count > 1 ? nums[1] : 0
                transform = transform.concatenating(CGAffineTransform(translationX: tx, y: ty))

            case "scale":
                let sx = nums.count > 0 ? nums[0] : 1
                let sy = nums.count > 1 ? nums[1] : sx
                transform = transform.concatenating(CGAffineTransform(scaleX: sx, y: sy))

            case "rotate":
                let angle = (nums.count > 0 ? nums[0] : 0) * .pi / 180
                if nums.count >= 3 {
                    let cx = nums[1]
                    let cy = nums[2]
                    let t = CGAffineTransform(translationX: cx, y: cy)
                        .rotated(by: angle)
                        .translatedBy(x: -cx, y: -cy)
                    transform = transform.concatenating(t)
                } else {
                    transform = transform.concatenating(CGAffineTransform(rotationAngle: angle))
                }

            case "matrix":
                if nums.count >= 6 {
                    let m = CGAffineTransform(a: nums[0], b: nums[1], c: nums[2], d: nums[3], tx: nums[4], ty: nums[5])
                    transform = transform.concatenating(m)
                }

            default:
                break
            }
            skipSeparators()
        }

        return transform
    }

    private enum PathToken {
        case command(Character)
        case number(CGFloat)
    }

    private func parsePath(_ d: String) -> [CGPoint] {
        let tokens = tokenizePath(d)
        var points: [CGPoint] = []

        var index = 0
        var command: Character = " "
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?

        func readNumber() -> CGFloat? {
            guard index < tokens.count else { return nil }
            if case .number(let n) = tokens[index] {
                index += 1
                return n
            }
            return nil
        }

        func addPoint(_ p: CGPoint) {
            if points.isEmpty || !samePoint(points.last!, p) {
                points.append(p)
            }
            current = p
        }

        func sampleCubic(from p0: CGPoint, c1: CGPoint, c2: CGPoint, to p3: CGPoint, segments: Int = 16) {
            guard segments > 0 else {
                addPoint(p3)
                return
            }
            for i in 1...segments {
                let t = CGFloat(i) / CGFloat(segments)
                let mt = 1 - t
                let x = mt * mt * mt * p0.x
                    + 3 * mt * mt * t * c1.x
                    + 3 * mt * t * t * c2.x
                    + t * t * t * p3.x
                let y = mt * mt * mt * p0.y
                    + 3 * mt * mt * t * c1.y
                    + 3 * mt * t * t * c2.y
                    + t * t * t * p3.y
                addPoint(CGPoint(x: x, y: y))
            }
        }

        func sampleQuad(from p0: CGPoint, c1: CGPoint, to p2: CGPoint, segments: Int = 12) {
            guard segments > 0 else {
                addPoint(p2)
                return
            }
            for i in 1...segments {
                let t = CGFloat(i) / CGFloat(segments)
                let mt = 1 - t
                let x = mt * mt * p0.x + 2 * mt * t * c1.x + t * t * p2.x
                let y = mt * mt * p0.y + 2 * mt * t * c1.y + t * t * p2.y
                addPoint(CGPoint(x: x, y: y))
            }
        }

        func sampleArc(
            from p0: CGPoint,
            rx: CGFloat,
            ry: CGFloat,
            xAxisRotation: CGFloat,
            largeArcFlag: Bool,
            sweepFlag: Bool,
            to p1: CGPoint
        ) {
            if samePoint(p0, p1) || rx == 0 || ry == 0 {
                addPoint(p1)
                return
            }

            let phi = xAxisRotation * .pi / 180
            let cosPhi = cos(phi)
            let sinPhi = sin(phi)

            let dx2 = (p0.x - p1.x) / 2
            let dy2 = (p0.y - p1.y) / 2

            let x1p = cosPhi * dx2 + sinPhi * dy2
            let y1p = -sinPhi * dx2 + cosPhi * dy2

            var rxAbs = abs(rx)
            var ryAbs = abs(ry)

            let lambda = (x1p * x1p) / (rxAbs * rxAbs) + (y1p * y1p) / (ryAbs * ryAbs)
            if lambda > 1 {
                let scale = sqrt(lambda)
                rxAbs *= scale
                ryAbs *= scale
            }

            let rxSq = rxAbs * rxAbs
            let rySq = ryAbs * ryAbs
            let x1pSq = x1p * x1p
            let y1pSq = y1p * y1p

            let sign: CGFloat = (largeArcFlag == sweepFlag) ? -1 : 1
            var sq = (rxSq * rySq - rxSq * y1pSq - rySq * x1pSq) / (rxSq * y1pSq + rySq * x1pSq)
            if sq < 0 { sq = 0 }
            let coef = sign * sqrt(sq)
            let cxp = coef * (rxAbs * y1p / ryAbs)
            let cyp = coef * (-ryAbs * x1p / rxAbs)

            let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
            let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2

            func angle(u: CGPoint, v: CGPoint) -> CGFloat {
                let dot = u.x * v.x + u.y * v.y
                let det = u.x * v.y - u.y * v.x
                return atan2(det, dot)
            }

            let v1 = CGPoint(x: (x1p - cxp) / rxAbs, y: (y1p - cyp) / ryAbs)
            let v2 = CGPoint(x: (-x1p - cxp) / rxAbs, y: (-y1p - cyp) / ryAbs)

            let startAngle = angle(u: CGPoint(x: 1, y: 0), v: v1)
            var deltaAngle = angle(u: v1, v: v2)

            if !sweepFlag && deltaAngle > 0 {
                deltaAngle -= 2 * .pi
            } else if sweepFlag && deltaAngle < 0 {
                deltaAngle += 2 * .pi
            }

            let segments = max(8, Int(abs(deltaAngle) / (.pi / 6)))
            for i in 1...segments {
                let t = CGFloat(i) / CGFloat(segments)
                let theta = startAngle + deltaAngle * t
                let cosTheta = cos(theta)
                let sinTheta = sin(theta)
                let x = cosPhi * rxAbs * cosTheta - sinPhi * ryAbs * sinTheta + cx
                let y = sinPhi * rxAbs * cosTheta + cosPhi * ryAbs * sinTheta + cy
                addPoint(CGPoint(x: x, y: y))
            }
        }

        while index < tokens.count {
            if case .command(let c) = tokens[index] {
                command = c
                index += 1
            }

            switch command {
            case "M":
                if let x = readNumber(), let y = readNumber() {
                    let p = CGPoint(x: x, y: y)
                    addPoint(p)
                    subpathStart = p
                    command = "L"
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "m":
                if let x = readNumber(), let y = readNumber() {
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    addPoint(p)
                    subpathStart = p
                    command = "l"
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "L":
                if let x = readNumber(), let y = readNumber() {
                    addPoint(CGPoint(x: x, y: y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "l":
                if let x = readNumber(), let y = readNumber() {
                    addPoint(CGPoint(x: current.x + x, y: current.y + y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "H":
                if let x = readNumber() {
                    addPoint(CGPoint(x: x, y: current.y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "h":
                if let x = readNumber() {
                    addPoint(CGPoint(x: current.x + x, y: current.y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "V":
                if let y = readNumber() {
                    addPoint(CGPoint(x: current.x, y: y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "v":
                if let y = readNumber() {
                    addPoint(CGPoint(x: current.x, y: current.y + y))
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "Z", "z":
                addPoint(subpathStart)
                lastCubicControl = nil
                lastQuadControl = nil

            case "C":
                if let x1 = readNumber(), let y1 = readNumber(),
                   let x2 = readNumber(), let y2 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let c1 = CGPoint(x: x1, y: y1)
                    let c2 = CGPoint(x: x2, y: y2)
                    let p = CGPoint(x: x, y: y)
                    sampleCubic(from: current, c1: c1, c2: c2, to: p)
                    lastCubicControl = c2
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "c":
                if let x1 = readNumber(), let y1 = readNumber(),
                   let x2 = readNumber(), let y2 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let c1 = CGPoint(x: current.x + x1, y: current.y + y1)
                    let c2 = CGPoint(x: current.x + x2, y: current.y + y2)
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    sampleCubic(from: current, c1: c1, c2: c2, to: p)
                    lastCubicControl = c2
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "S":
                if let x2 = readNumber(), let y2 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let reflected = lastCubicControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let c2 = CGPoint(x: x2, y: y2)
                    let p = CGPoint(x: x, y: y)
                    sampleCubic(from: current, c1: reflected, c2: c2, to: p)
                    lastCubicControl = c2
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "s":
                if let x2 = readNumber(), let y2 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let reflected = lastCubicControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let c2 = CGPoint(x: current.x + x2, y: current.y + y2)
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    sampleCubic(from: current, c1: reflected, c2: c2, to: p)
                    lastCubicControl = c2
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "Q":
                if let x1 = readNumber(), let y1 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let c1 = CGPoint(x: x1, y: y1)
                    let p = CGPoint(x: x, y: y)
                    sampleQuad(from: current, c1: c1, to: p)
                    lastQuadControl = c1
                    lastCubicControl = nil
                } else {
                    index += 1
                }

            case "q":
                if let x1 = readNumber(), let y1 = readNumber(),
                   let x = readNumber(), let y = readNumber() {
                    let c1 = CGPoint(x: current.x + x1, y: current.y + y1)
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    sampleQuad(from: current, c1: c1, to: p)
                    lastQuadControl = c1
                    lastCubicControl = nil
                } else {
                    index += 1
                }

            case "T":
                if let x = readNumber(), let y = readNumber() {
                    let reflected = lastQuadControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let p = CGPoint(x: x, y: y)
                    sampleQuad(from: current, c1: reflected, to: p)
                    lastQuadControl = reflected
                    lastCubicControl = nil
                } else {
                    index += 1
                }

            case "t":
                if let x = readNumber(), let y = readNumber() {
                    let reflected = lastQuadControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    sampleQuad(from: current, c1: reflected, to: p)
                    lastQuadControl = reflected
                    lastCubicControl = nil
                } else {
                    index += 1
                }

            case "A":
                if let rx = readNumber(), let ry = readNumber(),
                   let xRot = readNumber(), let large = readNumber(),
                   let sweep = readNumber(), let x = readNumber(), let y = readNumber() {
                    let p = CGPoint(x: x, y: y)
                    sampleArc(
                        from: current,
                        rx: rx,
                        ry: ry,
                        xAxisRotation: xRot,
                        largeArcFlag: large != 0,
                        sweepFlag: sweep != 0,
                        to: p
                    )
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            case "a":
                if let rx = readNumber(), let ry = readNumber(),
                   let xRot = readNumber(), let large = readNumber(),
                   let sweep = readNumber(), let x = readNumber(), let y = readNumber() {
                    let p = CGPoint(x: current.x + x, y: current.y + y)
                    sampleArc(
                        from: current,
                        rx: rx,
                        ry: ry,
                        xAxisRotation: xRot,
                        largeArcFlag: large != 0,
                        sweepFlag: sweep != 0,
                        to: p
                    )
                    lastCubicControl = nil
                    lastQuadControl = nil
                } else {
                    index += 1
                }

            default:
                index += 1
            }
        }

        return points
    }

    private func tokenizePath(_ d: String) -> [PathToken] {
        var tokens: [PathToken] = []
        let chars = Array(d)
        var i = 0

        func isCommand(_ c: Character) -> Bool {
            "MmLlHhVvCcSsQqTtAaZz".contains(c)
        }

        while i < chars.count {
            let c = chars[i]

            if isCommand(c) {
                tokens.append(.command(c))
                i += 1
                continue
            }

            if c == " " || c == "," || c == "\n" || c == "\t" || c == "\r" {
                i += 1
                continue
            }

            var num = ""
            if c == "-" || c == "+" || c == "." || c.isNumber {
                num.append(c)
                i += 1

                while i < chars.count {
                    let n = chars[i]
                    if n.isNumber || n == "." || n == "e" || n == "E" || n == "-" || n == "+" {
                        if (n == "-" || n == "+"), let last = num.last, last != "e" && last != "E" {
                            break
                        }
                        if n == ".", num.contains(".") {
                            break
                        }
                        num.append(n)
                        i += 1
                    } else {
                        break
                    }
                }

                if let value = Double(num) {
                    tokens.append(.number(CGFloat(value)))
                }
                continue
            }

            i += 1
        }

        return tokens
    }
}
