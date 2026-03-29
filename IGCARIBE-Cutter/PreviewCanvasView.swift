import SwiftUI
import AppKit

struct PreviewPolyline: Identifiable {
    let id = UUID()
    var route: CutterRoute
    var colorName: String
    var points: [CGPoint]
}

struct PreviewCanvasView: View {
    var boardWidth: CGFloat
    var boardHeight: CGFloat
    var polylines: [PreviewPolyline]
    var previewImage: NSImage?

    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let padding: CGFloat = 20
            let safeBoardWidth = max(boardWidth, 1)
            let safeBoardHeight = max(boardHeight, 1)

            let availableWidth = max(geo.size.width - padding * 2, 1)
            let availableHeight = max(geo.size.height - padding * 2, 1)

            let scaleX = availableWidth / safeBoardWidth
            let scaleY = availableHeight / safeBoardHeight
            let baseScale = min(scaleX, scaleY)

            let fittedWidth = safeBoardWidth * baseScale
            let fittedHeight = safeBoardHeight * baseScale

            let centerX = geo.size.width / 2
            let centerY = geo.size.height / 2

            let drawPolylines = polylines.filter { $0.points.count >= 2 }

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(NSColor.controlBackgroundColor))

                ZStack {
                    Rectangle()
                        .fill(Color.white.opacity(0.35))

                    if let previewImage {
                        Image(nsImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .padding(6)
                            .opacity(0.85)
                    }

                    Rectangle()
                        .stroke(Color(red: 0.1059, green: 0.2078, blue: 0.3647), lineWidth: 1)

                    ForEach(drawPolylines) { poly in
                        Path { path in
                            guard let first = poly.points.first else { return }

                            path.move(to: convertPoint(
                                first,
                                boardWidth: safeBoardWidth,
                                boardHeight: safeBoardHeight,
                                scale: baseScale
                            ))

                            for point in poly.points.dropFirst() {
                                path.addLine(to: convertPoint(
                                    point,
                                    boardWidth: safeBoardWidth,
                                    boardHeight: safeBoardHeight,
                                    scale: baseScale
                                ))
                            }
                        }
                        .stroke(colorFromHex(poly.colorName), lineWidth: 1.8)
                    }
                }
                .frame(width: fittedWidth, height: fittedHeight)
                .scaleEffect(zoom, anchor: .center)
                .offset(pan)
                .position(x: centerX, y: centerY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        pan = CGSize(
                            width: lastPan.width + value.translation.width,
                            height: lastPan.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        lastPan = pan
                    }
            )
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let newZoom = lastZoom * value
                        zoom = min(max(newZoom, 0.5), 20)
                    }
                    .onEnded { _ in
                        lastZoom = zoom
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    zoom = 1.0
                    lastZoom = 1.0
                    pan = .zero
                    lastPan = .zero
                }
            }
        }
    }

    private func convertPoint(
        _ point: CGPoint,
        boardWidth: CGFloat,
        boardHeight: CGFloat,
        scale: CGFloat
    ) -> CGPoint {
        let x = point.x * scale
        let y = point.y * scale
        return CGPoint(x: x, y: y)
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
}
