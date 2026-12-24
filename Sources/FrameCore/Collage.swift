import Foundation

public enum GridMode: String, Codable, Sendable, CaseIterable {
    case one = "单张", vertical = "上下两张", horizontal = "左右两张"
    case three = "三张", four = "四宫格", five = "五张", six = "六张"
    case seven = "七张", eight = "八张", nine = "九宫格"

    public static let limit = 9
    public var count: Int {
        switch self {
        case .one: return 1
        case .vertical, .horizontal: return 2
        case .three: return 3
        case .four: return 4
        case .five: return 5
        case .six: return 6
        case .seven: return 7
        case .eight: return 8
        case .nine: return 9
        }
    }

    public static func automatic(_ count: Int, in size: CGSize) -> Self {
        if count == 2 { return size.width >= size.height ? .horizontal : .vertical }
        return allCases.first { $0.count == count } ?? .one
    }
}

public enum CollageLayout: String, Codable, Sendable, CaseIterable {
    case grid = "网格", row = "横排", column = "竖排"
}

public extension Studio {
    var primaryIndex: Int { primaryCell ?? 0 }

    // 附图按显示顺序保存，主照片始终由文档提供，移动时不复制原片。
    func extraIndex(at cell: Int) -> Int? {
        if cell == primaryIndex { return nil }
        return cell < primaryIndex ? cell : cell - 1
    }

    func extra(at cell: Int) -> Artwork? {
        guard let i = extraIndex(at: cell), others.indices.contains(i) else { return nil }
        return others[i]
    }

    mutating func swapCells(_ a: Int, _ b: Int) {
        guard a != b, (0..<grid.count).contains(a), (0..<grid.count).contains(b) else { return }
        var pictures = others
        pictures.insert(nil, at: primaryIndex)
        pictures.swapAt(a, b)
        let primary = a == primaryIndex ? b : b == primaryIndex ? a : primaryIndex
        pictures.remove(at: primary)
        primaryCell = primary == 0 ? nil : primary
        others = pictures
        placements.swapAt(a, b)
    }

    mutating func selectGrid(_ next: GridMode) {
        if grid == .one && next != .one && mode == .original { sizing = .originalCollage }
        if next == .one && sizing == .originalCollage { sizing = .original }
        if primaryIndex >= next.count { swapCells(0, primaryIndex) }
        if next != grid {
            partition = grid.count == 2 && next.count == 2 ? partition?.transposed() : nil
        }
        grid = next
        if next.count <= 2 { arrangement = nil }
    }

    mutating func removeExtra(at cell: Int, in size: CGSize) {
        guard let i = extraIndex(at: cell), (0..<grid.count).contains(cell) else { return }
        others.remove(at: i)
        others.append(nil)
        placements.remove(at: cell)
        placements.append(Placement())
        if primaryIndex > cell { primaryCell = primaryIndex == 1 ? nil : primaryIndex - 1 }
        if grid == .three, let arrangement, arrangement != .grid {
            selectGrid(arrangement == .row ? .horizontal : .vertical)
        } else {
            selectGrid(.automatic(grid.count - 1, in: size))
        }
    }

    // 不满一行时均分该行，避免空格或重复照片。横向画布的三张布局采用左一右二。
    private func lines(in size: CGSize) -> (counts: [Int], transpose: Bool) {
        switch grid {
        case .one: return ([1], false)
        case .horizontal: return ([1, 1], true)
        case .vertical: return ([1, 1], false)
        default: break
        }
        if arrangement == .row { return ([grid.count], false) }
        if arrangement == .column { return ([grid.count], true) }
        let wide = size.width > size.height
        switch grid {
        case .three: return ([1, 2], wide)
        case .four: return ([2, 2], false)
        case .five: return ([2, 3], false)
        case .six: return (wide ? [3, 3] : [2, 2, 2], false)
        case .seven: return ([2, 3, 2], false)
        case .eight: return ([3, 2, 3], false)
        case .nine: return ([3, 3, 3], false)
        default: return ([1], false)
        }
    }

    private func basePlan(in size: CGSize) -> CollagePlan {
        if let partition, partition.valid(for: grid.count) { return partition }
        let (counts, transpose) = lines(in: size)
        return CollagePlan(counts, transpose: transpose)
    }

    private func originalLayout(for pixels: CGSize) -> (size: CGSize, plan: CollagePlan) {
        let sizes = (0..<grid.count).map { placements[$0].croppedSize(extra(at: $0)?.size ?? pixels) }
        return basePlan(in: pixels).originalLayout(sizes, gap: gap, automatic: partition == nil)
    }

    func collageSize(for pixels: CGSize) -> CGSize { originalLayout(for: pixels).size }

    func plan(in size: CGSize, primary: CGSize? = nil) -> CollagePlan {
        // 以主照片方向决定行列，避免合成后宽高比改变又反向排版。
        if mode == .originalCollage, let primary { return originalLayout(for: primary).plan }
        return basePlan(in: size)
    }

    func cells(_ frame: CGRect, primary: CGSize? = nil) -> [CGRect] {
        plan(in: frame.size, primary: primary).geometry(in: frame, gap: gap).cells
    }

    mutating func setPreset(_ preset: CollagePreset?) {
        if preset != nil { arrangement = nil }
        partition = preset?.plan(for: grid)
    }

    mutating func preserveCollage(from base: Studio) {
        grid = base.grid
        arrangement = base.arrangement
        partition = base.partition
        primaryCell = base.primaryCell
        gap = base.gap
        placements = base.placements
        others = base.others
    }
}
