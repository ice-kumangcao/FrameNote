import CoreGraphics

extension CanvasRenderer {
    // 将每条边分成完整的波浪，波峰与圆角相切，横竖版均不截断波纹。
    static func softWave(_ rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let short = min(rect.width, rect.height)
        let corner = short * 0.046
        let depth = short * 0.014
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        path.move(to: CGPoint(x: rect.minX + corner, y: rect.minY))
        for side in 0..<4 {
            let start = corners[side], end = corners[(side + 1) % 4]
            let length = side.isMultiple(of: 2) ? rect.width : rect.height
            let dx = (end.x - start.x) / length, dy = (end.y - start.y) / length
            func point(_ distance: CGFloat, _ inset: CGFloat) -> CGPoint {
                CGPoint(x: start.x + distance * dx - inset * dy, y: start.y + distance * dy + inset * dx)
            }
            let span = length - 2 * corner
            let waves = min(500, max(1, Int((span / (short * 0.14)).rounded())))
            let half = span / CGFloat(waves * 2)
            for i in 0..<(waves * 2) {
                let x = corner + CGFloat(i) * half
                let inset: CGFloat = i.isMultiple(of: 2) ? 0 : depth
                path.addCurve(to: point(x + half, depth - inset),
                              control1: point(x + half * 0.4, inset),
                              control2: point(x + half * 0.6, depth - inset))
            }
            path.addArc(tangent1End: end, tangent2End: corners[(side + 2) % 4], radius: corner)
        }
        path.closeSubpath()
        return path
    }

    // 在留白里画纸边，齿孔只露出底色，照片本身保留矩形。
    static func stampPaper(_ cell: CGRect, _ clearance: CGFloat, _ paper: RGBA, _ ink: RGBA, _ ctx: CGContext) {
        let edge = min(clearance, min(cell.width, cell.height) * 0.075)
        guard edge > 0 else { return }
        let sheet = cell.insetBy(dx: -edge * 0.77, dy: -edge * 0.77)
        let radius = edge * 0.14
        let path = CGMutablePath()
        path.addRect(sheet)
        path.addRect(cell)
        func punch(_ x: CGFloat, _ y: CGFloat) {
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        for vertical in [false, true] {
            let span = vertical ? sheet.height : sheet.width
            let count = min(500, max(1, Int((span / (edge * 0.56)).rounded())))
            for i in 0..<count {
                let offset = span * (CGFloat(i) + 0.5) / CGFloat(count)
                if vertical {
                    punch(sheet.minX, sheet.minY + offset)
                    punch(sheet.maxX, sheet.minY + offset)
                } else {
                    punch(sheet.minX + offset, sheet.minY)
                    punch(sheet.minX + offset, sheet.maxY)
                }
            }
        }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: sheet)
        ctx.setFillColor(paper.cgColor)
        ctx.addPath(path)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(edge * 0.023)
        ctx.stroke(cell.insetBy(dx: -edge * 0.15, dy: -edge * 0.15))
    }

    // 长边外侧排齿孔，两端留相同的空隙。
    static func filmHoles(_ cell: CGRect, _ clearance: CGFloat, _ color: RGBA, _ ctx: CGContext) {
        let edge = min(clearance, 0.06 * min(cell.width, cell.height))
        guard edge > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: cell.midX, y: cell.midY)
        if cell.width > cell.height { ctx.rotate(by: .pi / 2) }
        let width = min(cell.width, cell.height)
        let height = max(cell.width, cell.height)
        let count = min(400, max(1, Int((height / (edge * 1.3)).rounded())))
        ctx.setFillColor(color.cgColor)
        for side: CGFloat in [-1, 1] {
            let x = side * (width + edge) / 2
            for i in 0..<count {
                let y = height * ((CGFloat(i) + 0.5) / CGFloat(count) - 0.5)
                let hole = CGRect(x: x - edge * 0.20, y: y - edge * 0.28, width: edge * 0.40, height: edge * 0.56)
                ctx.addPath(path(hole, radius: edge * 0.075))
            }
        }
        ctx.fillPath()
    }

    static func paperTape(_ cell: CGRect, _ clearance: CGFloat, _ color: RGBA, _ ctx: CGContext) {
        let unit = min(clearance, min(cell.width, cell.height) * 0.075)
        guard unit > 0 else { return }
        for side: CGFloat in [-1, 1] {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: cell.midX + side * (cell.width / 2 - 0.46 * unit),
                            y: cell.midY + side * (cell.height / 2 - 0.46 * unit))
            ctx.rotate(by: -.pi / 4)
            ctx.scaleBy(x: unit, y: unit)
            let tape = CGMutablePath()
            tape.move(to: CGPoint(x: -1.53, y: -0.31))
            for end: CGFloat in [1, -1] {
                for i in 0...10 {
                    let x: CGFloat = i.isMultiple(of: 2) ? 1.53 : 1.48
                    tape.addLine(to: CGPoint(x: x * end, y: (CGFloat(i) * 0.062 - 0.31) * end))
                }
            }
            tape.closeSubpath()
            ctx.addPath(tape)
            ctx.clip()
            ctx.setFillColor(color.cgColor)
            ctx.setAlpha(0.84)
            ctx.fill(tape.boundingBox)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.44))
            ctx.setLineWidth(0.042)
            for i in -9...9 {
                let x = CGFloat(i) * 0.19
                ctx.move(to: CGPoint(x: x, y: -0.32))
                ctx.addLine(to: CGPoint(x: x + 0.34, y: 0.32))
            }
            ctx.strokePath()
        }
    }
}
