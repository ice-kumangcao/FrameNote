import Foundation

/// 快捷样式只设置可编辑的边框参数，不生成位图或额外图层。
public enum FramePreset: String, Codable, CaseIterable, Sendable {
    case instant = "拍立得", postage = "复古邮票", mint = "薄荷波浪"
    case film = "胶片日记", journal = "手账胶带", rose = "粉色花边"

    public func style(for size: CGSize) -> CanvasStyle {
        let short = min(size.width, size.height)
        func pixels(_ ratio: CGFloat) -> Int { Int((short * ratio).rounded()) }
        var frame = CanvasStyle()
        frame.studio.preset = self
        switch self {
        case .instant:
            frame.background = RGBA(0.994, 0.989, 0.969)
            frame.margins = Margins(all: pixels(0.043))
            frame.margins.bottom = pixels(0.135)
            frame.radius = pixels(0.008)
            frame.borderWidth = pixels(0.0015)
            frame.borderColor = RGBA(0.80, 0.79, 0.75)
        case .postage:
            frame.background = RGBA(0.79, 0.68, 0.53)
            frame.studio.accent = RGBA(1, 0.968, 0.875)
            frame.studio.trim = .postage
            frame.margins = Margins(all: pixels(0.062))
            frame.borderWidth = pixels(0.0025)
            frame.borderColor = RGBA(0.58, 0.34, 0.21)
        case .mint:
            frame.background = RGBA(0.77, 0.91, 0.85)
            frame.studio.shape = .softWave
            frame.margins = Margins(all: pixels(0.037))
            frame.borderWidth = pixels(0.007)
            frame.borderColor = RGBA(0.985, 1, 0.97)
        case .film:
            frame.background = RGBA(0.095, 0.093, 0.10)
            frame.studio.accent = RGBA(0.97, 0.91, 0.78)
            frame.studio.trim = .filmEdge
            frame.margins = Margins(all: pixels(0.05))
            frame.radius = pixels(0.012)
        case .journal:
            frame.background = RGBA(0.975, 0.96, 0.915)
            frame.studio.surface = .grid
            frame.studio.accent = RGBA(0.57, 0.65, 0.53)
            frame.studio.trim = .washi
            frame.margins = Margins(all: pixels(0.052))
            frame.borderWidth = pixels(0.012)
            frame.borderColor = .white
            frame.studio.shadow = true
        case .rose:
            frame.background = RGBA(0.976, 0.85, 0.855)
            frame.studio.trim = .lace
            frame.radius = pixels(0.068)
            frame.margins = Margins(all: pixels(0.038))
            frame.borderWidth = pixels(0.018)
            frame.borderColor = RGBA(1, 0.986, 0.96)
        }
        return frame
    }
}
