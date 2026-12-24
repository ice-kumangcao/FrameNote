import AppKit
import FrameCore

extension Editor {
    var availableCells: [Int] {
        let current = style.studio
        return (0..<GridMode.limit).filter {
            $0 != current.primaryIndex && ($0 >= current.grid.count || current.extra(at: $0) == nil)
        }
    }

    func pickPhotos(replacing: Bool = false) {
        guard canExport else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = !replacing
        panel.prompt = replacing ? "替换此格" : "添加到拼图"
        if !replacing { panel.message = "还可添加 \(availableCells.count) 张照片，优先填入空位。" }
        let session = sessionID, target = replacing ? cell : nil
        panel.begin { [weak self] result in
            guard let self, result == .OK, session == sessionID else { return }
            addPhotos(panel.urls, replacing: target)
        }
    }

    func insertPhotos(_ photos: [Artwork], replacing index: Int? = nil) {
        let slots = index.map { [$0] } ?? Array(availableCells.prefix(photos.count))
        guard let first = slots.first, let last = slots.last, slots.count == photos.count else { return }
        select(nil)
        let size = document?.layout.image.size ?? viewport.image
        studio { current in
            if last >= current.grid.count {
                current.selectGrid(.automatic(last + 1, in: size))
            }
            for (slot, picture) in zip(slots, photos) {
                guard let i = current.extraIndex(at: slot) else { continue }
                current.others[i] = picture
                // 空位之前可能显示的是主图副本，局部编辑不能套给新照片。
                current.placements[slot].retouch = nil
                if index != nil { current.placements[slot] = Placement() }
            }
        }
        activeCell = first
        inspector = .collage
        showInspector = true
        dragPhoto = true
        viewport.setZoom(nil)
    }

    func chooseGrid(_ next: GridMode) {
        select(nil)
        let selection = style.studio.grid.count == next.count ? cell : 0
        studio { $0.selectGrid(next) }
        activeCell = selection
        dragPhoto = next != .one || style.studio.overlay != nil || style.studio.mode == .fixed
        if next != .one { inspector = .collage }
    }

    func shiftCell(_ step: Int) {
        swapPhotos(cell, cell + step)
    }

    func swapPhotos(_ from: Int, _ to: Int) {
        let visible = 0..<style.studio.grid.count
        guard from != to, visible.contains(from), visible.contains(to), canExport else { return }
        select(nil)
        studio { $0.swapCells(from, to) }
        activeCell = to
    }

    func choosePreset(_ preset: CollagePreset?) {
        select(nil)
        studio { $0.setPreset(preset) }
        dragPhoto = true
    }

    func applyToneToAll() {
        finishAction()
        let value = style.studio.placements[cell].tone
        studio { current in
            for i in 0..<current.grid.count { current.placements[i].tone = value }
        }
    }

    func setTone(_ tone: PhotoTone) {
        let index = cell
        studio { $0.placements[index].tone = tone == PhotoTone() ? nil : tone }
    }

    func removeCell() {
        let index = cell
        guard let doc = document, index != style.studio.primaryIndex else { return }
        finishAction()
        studio { $0.removeExtra(at: index, in: doc.layout.image.size) }
        activeCell = min(index, style.studio.grid.count - 1)
    }
}
