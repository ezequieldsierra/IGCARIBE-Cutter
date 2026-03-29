import Foundation

struct CutterPoint: Hashable {
    var x: Int
    var y: Int

    init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

enum CutterCommandType {
    case move
    case draw
}

struct CutterPathCommand {
    var type: CutterCommandType
    var point: CutterPoint

    init(_ type: CutterCommandType, _ point: CutterPoint) {
        self.type = type
        self.point = point
    }
}

struct CutterPolyline {
    var route: CutterRoute
    var commands: [CutterPathCommand]

    init(route: CutterRoute, commands: [CutterPathCommand]) {
        self.route = route
        self.commands = commands
    }
}

struct CutterJobConfig {
    var fsizeWidth: Int
    var fsizeHeight: Int
    var cmd32Width: Int
    var cmd32Height: Int
    var cmd32MarginX: Int
    var cmd32MarginY: Int
    var cmd35Tool: Int
    var cmd35Speed: Int
    var cmd35Mode: Int

    static let standard = CutterJobConfig(
        fsizeWidth: 35560,
        fsizeHeight: 24404,
        cmd32Width: 35560,
        cmd32Height: 24404,
        cmd32MarginX: 4025,
        cmd32MarginY: 4296,
        cmd35Tool: 2,
        cmd35Speed: 1,
        cmd35Mode: 0
    )
}

enum JobBuilder {
    static func makeInitializeJob(config: CutterJobConfig = .standard) -> String {
        let parts = headerParts(config: config, cameraMode: false) + ["U0,0", "@", "@"]
        return parts.joined(separator: " ") + "\n"
    }

    static func makeTestSquareJob(
        route: CutterRoute = .left,
        originX: Int = 2000,
        originY: Int = 2000,
        size: Int = 2000,
        config: CutterJobConfig = .standard
    ) -> String {
        let x1 = originX
        let y1 = originY
        let x2 = originX + size
        let y2 = originY + size

        let polyline = CutterPolyline(
            route: route,
            commands: [
                CutterPathCommand(.move, CutterPoint(x1, y1)),
                CutterPathCommand(.draw, CutterPoint(x1, y1)),
                CutterPathCommand(.draw, CutterPoint(x2, y1)),
                CutterPathCommand(.draw, CutterPoint(x2, y2)),
                CutterPathCommand(.draw, CutterPoint(x1, y2)),
                CutterPathCommand(.draw, CutterPoint(x1, y1)),
                CutterPathCommand(.draw, CutterPoint(x1, y1)),
                CutterPathCommand(.move, CutterPoint(x1, y1))
            ]
        )

        return makeJob(polylines: [polyline], config: config)
    }

    static func makeJob(
        polylines: [CutterPolyline],
        config: CutterJobConfig = .standard,
        cameraMode: Bool = false
    ) -> String {
        var parts = headerParts(config: config, cameraMode: cameraMode)

        let body = polylines
            .compactMap { polylineString(for: $0) }
            .filter { !$0.isEmpty }

        parts.append(contentsOf: body)
        parts.append("U0,0")
        parts.append("@")
        if cameraMode {
            parts.append("@")
        }

        return parts.joined(separator: " ") + "\n"
    }

    static func makeJobFromColorRows(
        _ rows: [CutterColorRow],
        config: CutterJobConfig = .standard
    ) -> String {
        var polylines: [CutterPolyline] = []
        var currentY = 1000

        for row in rows {
            switch row.route {
            case .ignore, .marks:
                continue
            case .left, .right:
                let polyline = CutterPolyline(
                    route: row.route,
                    commands: [
                        CutterPathCommand(.move, CutterPoint(1000, currentY)),
                        CutterPathCommand(.draw, CutterPoint(1000, currentY)),
                        CutterPathCommand(.draw, CutterPoint(5000, currentY))
                    ]
                )
                polylines.append(polyline)
                currentY += 1000
            }
        }

        return makeJob(polylines: polylines, config: config, cameraMode: false)
    }

    static func makeJobFromPointLists(
        leftPaths: [[CutterPoint]],
        rightPaths: [[CutterPoint]],
        config: CutterJobConfig = .standard
    ) -> String {
        var polylines: [CutterPolyline] = []

        for path in leftPaths {
            if let polyline = polylineFromPoints(path, route: .left) {
                polylines.append(polyline)
            }
        }

        for path in rightPaths {
            if let polyline = polylineFromPoints(path, route: .right) {
                polylines.append(polyline)
            }
        }

        return makeJob(polylines: polylines, config: config, cameraMode: false)
    }

    static func polylineFromPoints(
        _ points: [CutterPoint],
        route: CutterRoute
    ) -> CutterPolyline? {
        guard let first = points.first else { return nil }

        var commands: [CutterPathCommand] = []
        commands.append(CutterPathCommand(.move, first))
        commands.append(CutterPathCommand(.draw, first))

        for point in points.dropFirst() {
            commands.append(CutterPathCommand(.draw, point))
        }

        return CutterPolyline(route: route, commands: commands)
    }

    static func previewText(
        for polylines: [CutterPolyline],
        config: CutterJobConfig = .standard
    ) -> String {
        let totalPaths = polylines.count
        let totalCommands = polylines.reduce(0) { $0 + $1.commands.count }
        let leftCount = polylines.filter { $0.route == .left }.count
        let rightCount = polylines.filter { $0.route == .right }.count

        return """
        Preview ready | Paths: \(totalPaths) | Commands: \(totalCommands) | Left(P0): \(leftCount) | Right(P1): \(rightCount) | FSIZE: \(config.fsizeWidth)x\(config.fsizeHeight)
        """
    }

    private static func headerParts(config: CutterJobConfig, cameraMode: Bool) -> [String] {
        var parts: [String] = [
            "IN",
            "FSIZE\(config.fsizeWidth),\(config.fsizeHeight)",
            "CMD:32,\(config.cmd32Width),\(config.cmd32Height),\(config.cmd32MarginX),\(config.cmd32MarginY);"
        ]

        if cameraMode {
            parts.append("CMD:18,1;")
            parts.append("CMD:103,0;")
            parts.append("CMD:35,\(config.cmd35Tool),\(config.cmd35Speed),\(config.cmd35Mode);")
            parts.append("TB26,\(config.fsizeWidth),\(config.fsizeHeight)")
        } else {
            parts.append("CMD:35,\(config.cmd35Tool),\(config.cmd35Speed),\(config.cmd35Mode);")
        }

        return parts
    }

    private static func polylineString(for polyline: CutterPolyline) -> String? {
        guard polyline.route != .ignore else { return nil }
        guard !polyline.commands.isEmpty else { return nil }

        var parts: [String] = []
        parts.append(routeCode(for: polyline.route))

        for command in polyline.commands {
            switch command.type {
            case .move:
                parts.append("U\(command.point.x),\(command.point.y)")
            case .draw:
                parts.append("D\(command.point.x),\(command.point.y)")
            }
        }

        return parts.joined(separator: " ")
    }

    private static func routeCode(for route: CutterRoute) -> String {
        switch route {
        case .ignore, .marks:
            return "P0"
        case .left:
            return "P0"
        case .right:
            return "P1"
        }
    }
}
