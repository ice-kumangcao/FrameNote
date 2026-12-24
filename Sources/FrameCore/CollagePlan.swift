import Foundation

public enum CollagePreset: String, Codable, Sendable {
    case leading = "前大", trailing = "后大"
    case left = "左大", right = "右大", top = "上大", bottom = "下大"
    case magazine = "杂志", mosaic = "错落"

    public static func choices(for grid: GridMode) -> [Self] {
        switch grid.count {
        case 1: return []
        case 2: return [.leading, .trailing]
        default: return [.left, .right, .top, .bottom, .magazine, .mosaic]
        }
    }

    public func plan(for grid: GridMode) -> CollagePlan? {
        guard Self.choices(for: grid).contains(self) else { return nil }
        let n = grid.count
        switch self {
        case .leading, .trailing:
            var result = CollagePlan([1, 1], transpose: grid == .horizontal)
            result.cuts = [self == .leading ? 2.0 / 3 : 1.0 / 3]
            return result
        case .left, .right, .top, .bottom:
            let first = self == .left || self == .top
            let rest = n <= 5 ? [n-1] : [(n-1)/2, n/2]
            var result = CollagePlan(first ? [1] + rest : rest + [1], transpose: self == .left || self == .right)
            result.cuts = rest.count == 1 ? [first ? 0.62 : 0.38] : (first ? [0.52, 0.76] : [0.24, 0.48])
            return result
        case .magazine:
            let counts = n == 3 ? [3] : n <= 6 ? [2, n-2] : [2, n-5, 3]
            var result = CollagePlan(counts)
            result.bands[0] = n == 3 ? [0.22, 0.78] : [0.64]
            if counts.count > 1 { result.cuts = counts.count == 2 ? [0.65] : [0.46, 0.73] }
            return result
        case .mosaic:
            var result = CollagePlan(n == 3 ? [3] : n <= 6 ? [n/2, n-n/2] : [n-6, 3, 3], transpose: true)
            for i in result.bands.indices {
                let count = result.bands[i].count + 1
                let offset: CGFloat = i.isMultiple(of: 2) ? 0.28 : -0.28
                result.bands[i] = (1..<count).map { (CGFloat($0) + offset) / CGFloat(count) }
            }
            return result
        }
    }
}

public struct CollageDivider: Sendable {
    public let vertical: Bool
    public let center: CGPoint
    public let length: CGFloat
    fileprivate let band: Int?
    fileprivate let index: Int
    fileprivate let span: CGFloat

    public func distance(to point: CGPoint) -> CGFloat {
        let x = abs(point.x - center.x), y = abs(point.y - center.y)
        return hypot(vertical ? x : y, max(0, (vertical ? y : x) - length / 2))
    }
}

/// 每条分割线存储在扣除间距后的相对位置。先划分整行，再独立划分每行内的格子。
public struct CollagePlan: Codable, Equatable, Sendable {
    fileprivate var cuts: [CGFloat]
    fileprivate var bands: [[CGFloat]]
    private var transpose: Bool

    init(_ counts: [Int], transpose: Bool = false) {
        func evenly(_ count: Int) -> [CGFloat] { (1..<count).map { CGFloat($0) / CGFloat(count) } }
        self.transpose = transpose
        cuts = evenly(counts.count)
        bands = counts.map(evenly)
    }

    // 分割线仅重新分配已有像素。画布按原照片逐行合计，转置布局则逐列合计。
    func originalLayout(_ photos: [CGSize], gap: CGFloat, automatic: Bool) -> (size: CGSize, plan: Self) {
        // 等高横拼、等宽竖拼时按各自的像素分配格子，避免不同长度的照片被强制均分。
        func positions(_ lengths: [CGFloat]) -> [CGFloat] {
            let total = lengths.reduce(0, +)
            var offset: CGFloat = 0
            return lengths.dropLast().map { offset += $0; return offset / total }
        }
        var result = self
        var width: CGFloat = 0
        var heights = [CGFloat]()
        var start = 0
        for (i, band) in bands.enumerated() {
            let end = start + band.count + 1
            let row = photos[start..<end]
            let widths = row.map { transpose ? $0.height : $0.width }
            heights.append(row.map { transpose ? $0.width : $0.height }.max() ?? 0)
            width = max(width, widths.reduce(0, +) + CGFloat(band.count) * gap)
            if automatic { result.bands[i] = positions(widths) }
            start = end
        }
        let height = heights.reduce(0, +) + CGFloat(cuts.count) * gap
        if automatic { result.cuts = positions(heights) }
        let size = transpose ? CGSize(width: height.rounded(), height: width.rounded())
                             : CGSize(width: width.rounded(), height: height.rounded())
        // 极端比例下仍保留可拖动的最小格子。
        return (size, result.valid(for: photos.count) ? result : self)
    }

    func transposed() -> Self {
        var result = self
        result.transpose.toggle()
        return result
    }

    public func valid(for count: Int) -> Bool {
        guard bands.count == cuts.count + 1, bands.count <= count,
              bands.reduce(0, { $0 + $1.count + 1 }) == count else { return false }
        return ([cuts] + bands).allSatisfy { line in
            zip([0] + line, line + [1]).allSatisfy { $1 - $0 >= 0.03999 }
        }
    }

    public func moving(_ divider: CollageDivider, by delta: CGPoint) -> Self {
        var result = self
        if let band = divider.band, !bands.indices.contains(band) { return self }
        var line = divider.band.map { bands[$0] } ?? cuts
        let i = divider.index
        guard line.indices.contains(i), divider.span > 0 else { return self }
        let low = (i == 0 ? 0 : line[i - 1]) + 0.04
        let high = (i + 1 == line.count ? 1 : line[i + 1]) - 0.04
        let shift = (divider.vertical ? delta.x : delta.y) / divider.span
        line[i] = min(high, max(low, line[i] + shift))
        if let band = divider.band { result.bands[band] = line } else { result.cuts = line }
        return result
    }

    public func geometry(in frame: CGRect, gap: CGFloat) -> (cells: [CGRect], dividers: [CollageDivider]) {
        let w = transpose ? frame.height : frame.width, h = transpose ? frame.width : frame.height
        let spacing = min(max(0, gap), 0.8 * w / CGFloat(max(1, bands.map(\.count).max() ?? 0)),
                          0.8 * h / CGFloat(max(1, cuts.count)))
        func spans(_ line: [CGFloat], _ length: CGFloat) -> [(origin: CGFloat, length: CGFloat)] {
            let available = length - spacing * CGFloat(line.count)
            let ends = [CGFloat(0)] + line + [1]
            let snap = zip(ends, ends.dropFirst()).allSatisfy { ($1 - $0) * available >= 1 }
            return (0...line.count).map { i in
                let start = ends[i] * available + CGFloat(i) * spacing
                let end = ends[i+1] * available + CGFloat(i) * spacing
                if snap && length == length.rounded() { return (start.rounded(), end.rounded() - start.rounded()) }
                return (start, end - start)
            }
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            let r = transpose ? CGRect(x: y, y: x, width: height, height: width)
                              : CGRect(x: x, y: y, width: width, height: height)
            return r.offsetBy(dx: frame.minX, dy: frame.minY)
        }
        var cells = [CGRect](), dividers = [CollageDivider]()
        let rows = spans(cuts, h)
        for (i, row) in rows.enumerated() {
            if i > 0 {
                let y = (rows[i-1].origin + rows[i-1].length + row.origin) / 2
                dividers.append(CollageDivider(vertical: transpose, center: rect(w/2, y, 0, 0).origin,
                    length: w, band: nil, index: i-1, span: h - spacing * CGFloat(cuts.count)))
            }
            let columns = spans(bands[i], w)
            for (j, col) in columns.enumerated() {
                cells.append(rect(col.origin, row.origin, col.length, row.length))
                if j > 0 {
                    let x = (columns[j-1].origin + columns[j-1].length + col.origin) / 2
                    dividers.append(CollageDivider(vertical: !transpose,
                        center: rect(x, row.origin + row.length/2, 0, 0).origin, length: row.length,
                        band: i, index: j-1, span: w - spacing * CGFloat(bands[i].count)))
                }
            }
        }
        return (cells, dividers)
    }
}
