import SwiftUI
import FrameCore

struct InteractionSurface: NSViewRepresentable {
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> CanvasInput { CanvasInput(editor: editor) }
    func updateNSView(_ nsView: CanvasInput, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

final class CanvasInput: NSView {
    private let editor: Editor
    private var moving = false
    private var photoDrag: (index: Int, crop: Placement, start: CGPoint)?
    private var dividerDrag: (plan: CollagePlan, divider: CollageDivider, start: CGPoint)?
    private var dragSession: UUID?
    private var watermarkGrab: CGPoint?
    private var stickerGrab: CGPoint?
    private var lastPoint: CGPoint?

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .init("local.framenote.asset")] + Editor.imageTypes)
    }

    required init?(coder: NSCoder) { fatalError("No storyboard") }
    override var isFlipped: Bool { true }

    private func dropCell(_ sender: NSDraggingInfo) -> Int? {
        guard editor.inspector == .collage, let doc = editor.document, doc.style.studio.grid != .one,
              sender.draggingPasteboard.pasteboardItems?.count == 1,
              sender.draggingPasteboard.types?.contains(.fileURL) == true else { return nil }
        let point = editor.viewport.documentPoint(convert(sender.draggingLocation, from: nil))
        return doc.style.studio.cells(doc.layout.image, primary: doc.photo.pixels).firstIndex { $0.contains(point) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        editor.hovering = true
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let target = dropCell(sender)
        if editor.swapTarget != target { editor.swapTarget = target }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { editor.hovering = false; editor.swapTarget = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { draggingExited(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingExited(sender)
        if let data = sender.draggingPasteboard.data(forType:.init("local.framenote.asset")),
           let id = String(data:data,encoding:.utf8),
           let item = editor.library.items.first(where:{ $0.id == id }) {
            let p = editor.viewport.documentPoint(convert(sender.draggingLocation,from:nil))
            editor.library.used(item)
            editor.useArtwork(item.url,as:item.kind,at:p)
        } else if let index = dropCell(sender),
                  let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                      options: [.urlReadingFileURLsOnly: true]) as? [URL], files.count == 1 {
            editor.addPhotos(files, replacing: index)
        } else {
            editor.paste(from: sender.draggingPasteboard)
        }
        return true
    }

    override var acceptsFirstResponder: Bool { true }

    private func dividers(_ doc: EditDocument) -> [CollageDivider] {
        guard editor.inspector == .collage, doc.style.studio.grid != .one, editor.framePreview == nil else { return [] }
        let frame = doc.layout.image
        return doc.style.studio.plan(in: frame.size, primary: doc.photo.pixels).geometry(in: frame, gap: doc.style.studio.gap).dividers
    }

    override func resetCursorRects() {
        guard let doc = editor.document else { return }
        let view = editor.viewport
        for divider in dividers(doc) {
            let center = view.canvasPoint(divider.center)
            let length = divider.length * view.scale
            let w = divider.vertical ? 14 : length, h = divider.vertical ? length : 14
            let rect = CGRect(x: center.x-w/2, y: center.y-h/2, width: w, height: h).intersection(bounds)
            if !rect.isEmpty { addCursorRect(rect, cursor: divider.vertical ? .resizeLeftRight : .resizeUpDown) }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let document = editor.document else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let view = editor.viewport
        lastPoint = nil
        moving = false
        let p = view.documentPoint(point)
        let studio = document.style.studio
        let text = document.hit(at:p,tolerance:4/view.scale)
        let sticker = studio.stickers.reversed().first { $0.aboveText && $0.hit(p,size:view.image) }
            ?? studio.stickers.reversed().first { $0.hit(p,size:view.image) }
        photoDrag = nil
        dividerDrag = nil
        dragSession = editor.sessionID
        stickerGrab = nil
        watermarkGrab = nil
        if let divider = dividers(document).min(by: { $0.distance(to: p) < $1.distance(to: p) }),
           divider.distance(to: p) * view.scale <= 7 {
            editor.select(nil)
            dividerDrag = (studio.plan(in: document.layout.image.size, primary: document.photo.pixels), divider, p)
            editor.beginSlider()
        } else if let mark = document.watermarkLayout, mark.frame.contains(p) {
            editor.select(nil)
            editor.inspector = .watermark
            editor.showInspector = true
            watermarkGrab = CGPoint(x:mark.frame.minX-p.x,y:mark.frame.minY-p.y)
            editor.beginSlider()
        } else if let sticker, text == nil || sticker.aboveText {
            editor.pickSticker(sticker.id)
            let rect = sticker.rect(view.image)
            stickerGrab = CGPoint(x:rect.midX-p.x, y:rect.midY-p.y)
            editor.beginSlider()
        } else if let layer = text {
            editor.select(layer.id, edit: event.clickCount == 2)
            if event.clickCount == 1 {
                moving = true
                editor.beginMove(at: point)
            }
        } else {
            editor.select(nil)
            if let i = studio.cells(document.layout.image, primary: document.photo.pixels).firstIndex(where:{ $0.contains(p) }),
               editor.dragPhoto || (editor.inspector == .tone && studio.grid != .one) || (event.clickCount == 2 && (studio.overlay != nil || studio.mode == .fixed)) {
                editor.activeCell = i
                if editor.inspector != .tone { editor.inspector = studio.grid == .one ? .studio : .collage }
                editor.dragPhoto = true
                photoDrag = (i, studio.placements[i], p)
                editor.beginSlider()
            } else if event.clickCount == 2 {
                editor.viewport.setZoom(view.manualZoom == nil ? 1 : nil, anchor: point)
            } else {
                lastPoint = point
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard dragSession == editor.sessionID else { return }
        if let drag = dividerDrag {
            let p = editor.viewport.documentPoint(point)
            let plan = drag.plan.moving(drag.divider, by: CGPoint(x: p.x - drag.start.x, y: p.y - drag.start.y))
            editor.studio { $0.partition = plan }
        } else if let delta = watermarkGrab, let doc = editor.document, let mark = doc.watermarkLayout {
            let p = editor.viewport.documentPoint(point)
            let position = mark.position(origin:CGPoint(x:p.x+delta.x,y:p.y+delta.y),layout:doc.layout)
            editor.studio { $0.watermark?.custom = position }
        } else if let delta = stickerGrab {
            let p = editor.viewport.documentPoint(point)
            editor.positionSticker(CGPoint(x:p.x+delta.x,y:p.y+delta.y),snap:!event.modifierFlags.contains(.option))
        } else if let drag = photoDrag, let doc = editor.document {
            let p = editor.viewport.documentPoint(point)
            let cells = doc.style.studio.cells(doc.layout.image, primary: doc.photo.pixels)
            guard cells.indices.contains(drag.index) else { return }
            let target = cells.firstIndex { $0.contains(p) }
            let swap = target != drag.index && !event.modifierFlags.contains(.option) ? target : nil
            if editor.swapTarget != swap { editor.swapTarget = swap }
            let box = cells[drag.index]
            editor.studio { s in
                // 按起点计算位移，跨格时丢弃本次临时裁剪，交换的仍是拖动前的构图。
                var crop = drag.crop
                if swap == nil {
                    let source = crop.croppedSize(s.extra(at: drag.index)?.size ?? doc.photo.pixels)
                    let start = crop.displacement(source: source, in: box)
                    crop.offset = CGPoint(x: (start.x + p.x - drag.start.x) / box.width,
                                          y: (start.y + p.y - drag.start.y) / box.height)
                }
                s.placements[drag.index] = crop
            }
        } else if moving {
            editor.moveText(to: point, snap: !event.modifierFlags.contains(.option))
        } else if let lastPoint {
            editor.viewport.move(by: CGPoint(x: point.x - lastPoint.x, y: point.y - lastPoint.y))
            self.lastPoint = point
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = photoDrag, let target = editor.swapTarget, dragSession == editor.sessionID,
           let doc = editor.document {
            let p = editor.viewport.documentPoint(convert(event.locationInWindow, from: nil))
            let cells = doc.style.studio.cells(doc.layout.image, primary: doc.photo.pixels)
            if cells.indices.contains(target), cells[target].contains(p), !event.modifierFlags.contains(.option) {
                editor.swapPhotos(drag.index, target)
            }
        }
        if moving || photoDrag != nil || dividerDrag != nil || stickerGrab != nil || watermarkGrab != nil {
            editor.finishAction()
        }
        editor.swapTarget = nil
        watermarkGrab = nil
        photoDrag = nil
        dividerDrag = nil
        dragSession = nil
        stickerGrab = nil
        moving = false
        lastPoint = nil
    }

    override func keyDown(with event: NSEvent) {
        if editor.sticker != nil && editor.inspector == .sticker {
            if event.keyCode == 51 || event.keyCode == 117 { editor.shiftSticker(0); return }
            if event.keyCode == 53 { editor.pickSticker(nil); return }
        }
        guard editor.selected != nil else { super.keyDown(with: event); return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: editor.deleteText()
        case 53: editor.select(nil)
        case 36, 76: editor.select(editor.selectedID, edit: true)
        case 123: editor.nudge(dx: -step, dy: 0)
        case 124: editor.nudge(dx: step, dy: 0)
        case 125: editor.nudge(dx: 0, dy: step)
        case 126: editor.nudge(dx: 0, dy: -step)
        default: super.keyDown(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        guard editor.photo != nil else { return }
        editor.viewport.setZoom(editor.viewport.zoom * (1 + event.magnification),
                                anchor: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard editor.photo != nil else { return }
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let speed = event.hasPreciseScrollingDeltas ? 0.008 : 0.1
            editor.viewport.setZoom(editor.viewport.zoom * exp(event.scrollingDeltaY * speed),
                                    anchor: convert(event.locationInWindow, from: nil))
        } else {
            editor.viewport.move(by: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
        }
    }
}
