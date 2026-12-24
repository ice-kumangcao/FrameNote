import SwiftUI
import FrameCore

enum CropRatio: String, CaseIterable {
    case free = "自由", square = "1:1", landscape = "4:3", portrait = "3:4"
    case printWide = "3:2", printTall = "2:3", wide = "16:9", tall = "9:16"
    func normalized(in size: CGSize) -> CGFloat? {
        let parts = rawValue.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGFloat(parts[0] / parts[1]) * size.height / size.width
    }

    func centered(in size: CGSize) -> CGRect {
        guard let aspect = normalized(in: size) else { return PhotoCrop.full }
        let w = min(1, aspect), h = min(1, 1 / aspect)
        return CGRect(x: (1-w)/2, y: (1-h)/2, width: w, height: h)
    }
}

struct CropDrag {
    let start: CGPoint
    let rect: CGRect
    let anchor: CGPoint?

    init(_ start: CGPoint, rect: CGRect, display: CGSize) {
        self.start = start
        self.rect = rect
        let left = start.x < rect.midX, top = start.y < rect.midY
        let dx = abs(start.x - (left ? rect.minX : rect.maxX)) * display.width
        let dy = abs(start.y - (top ? rect.minY : rect.maxY)) * display.height
        if dx < 18 && dy < 18 {
            anchor = CGPoint(x: left ? rect.maxX : rect.minX, y: top ? rect.maxY : rect.minY)
        } else if rect.contains(start) && rect != PhotoCrop.full {
            anchor = nil
        } else { anchor = start }
    }

    func moved(to end: CGPoint, aspect: CGFloat?) -> CGRect {
        guard let a = anchor else {
            var result = rect
            result.origin.x = max(0, min(1 - rect.width, rect.minX + end.x - start.x))
            result.origin.y = max(0, min(1 - rect.height, rect.minY + end.y - start.y))
            return result
        }
        let left = end.x < a.x, up = end.y < a.y
        var w = abs(end.x-a.x), h = abs(end.y-a.y)
        if let aspect {
            w = min(max(w, h * aspect), left ? a.x : 1-a.x, (up ? a.y : 1-a.y)*aspect)
            h = w / aspect
        }
        guard w > 0.01 && h > 0.01 else { return rect }
        return CGRect(x: left ? a.x-w : a.x, y: up ? a.y-h : a.y, width: w, height: h)
            .intersection(PhotoCrop.full)
    }
}

struct PhotoWorkshop: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: Editor
    let source: CGImage
    let pixels: CGSize
    let index: Int
    let session: UUID
    let initial: Placement
    @ViewState private var tool: PhotoTool
    @ViewState private var crop: PhotoCrop
    @ViewState private var edits: PhotoRetouch
    @ViewState private var ratio = CropRatio.free
    @ViewState private var brush = BrushStroke.Kind.mosaic
    @ViewState private var diameter: CGFloat = 0.085
    @ViewState private var color = Color.red
    @ViewState private var comparing = false
    @ViewState private var cropDrag: CropDrag?
    @ViewState private var drawing: BrushStroke?
    @ViewState private var redo: [BrushStroke] = []
    @ViewState private var palette: RetouchPalette?
    @ViewState private var preparing = true
    @ViewState private var detecting = false
    @ViewState private var failure: String?
    @ViewState private var warning: String?
    @ViewState private var hovered: CGPoint?

    private struct Preparation: Equatable {
        let mask: PersonMask?
        let strength: CGFloat
    }

    init(editor: Editor, source: CGImage, doc: EditDocument, tool: PhotoTool) {
        self.editor = editor
        self.source = source
        index = editor.cell
        session = editor.sessionID
        pixels = doc.style.studio.extra(at: editor.cell)?.size ?? doc.photo.pixels
        let placement = doc.style.studio.placements[editor.cell]
        initial = placement
        _tool = ViewState(initialValue: tool)
        _crop = ViewState(initialValue: placement.selection ?? PhotoCrop())
        _edits = ViewState(initialValue: placement.retouch ?? PhotoRetouch())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Picker("工具", selection: $tool) {
                    ForEach(PhotoTool.allCases) { t in
                        Label(t.rawValue, systemImage: t.symbol).tag(t)
                    }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("应用") {
                    guard editor.sessionID == session, editor.cell == index,
                          editor.style.studio.placements[index] == initial else { dismiss(); return }
                    editor.applyPhotoEdit(crop, retouch: edits, at: index)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(preparing || detecting || failure != nil || !editor.canExport)
            }.padding(14)
            Divider()
            HStack(spacing: 0) {
                GeometryReader { space in
                    let k = min((space.size.width-44)/pixels.width, (space.size.height-44)/pixels.height)
                    let size = CGSize(width: pixels.width*k, height: pixels.height*k)
                    ZStack {
                        Color.black.opacity(0.86)
                        surface(size).frame(width: size.width, height: size.height)
                        if preparing || detecting {
                            ProgressView(detecting ? "正在识别人物…" : "更新预览…")
                                .padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    Text(tool.rawValue).font(.headline)
                    switch tool {
                    case .crop: cropTools
                    case .brush: brushTools
                    case .portrait: portraitTools
                    }
                    if let failure { Text(failure).foregroundStyle(.red) }
                    Spacer()
                    Divider()
                    HStack {
                        CompareControl(pressed: $comparing)
                        Spacer()
                        if editor.style.studio.grid != .one { Text("第 \(index + 1) 格") }
                    }
                }.controlSize(.small).padding(16).frame(width: 232)
            }
        }
        .frame(minWidth: 720, idealWidth: 900, minHeight: 490, idealHeight: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: Preparation(mask: edits.person, strength: edits.blur)) {
            preparing = true
            failure = nil
            let snapshot = edits
            do {
                if palette != nil { try await Task.sleep(for: .milliseconds(80)) }
                let result = try await Task.detached(priority: .userInitiated) { [source, initial] in
                    let base = try (initial.tone ?? PhotoTone()).workshopImage(source)
                    return try RetouchPalette(base, edits: snapshot, interactive: true)
                }.value
                guard !Task.isCancelled else { return }
                palette = result
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            preparing = false
        }
        .task(id: detecting) {
            guard detecting else { return }
            do {
                let mask = try await Task.detached(priority: .userInitiated) { [source] in
                    try PersonMask.detect(PhotoTone().workshopImage(source))
                }.value
                guard !Task.isCancelled else { return }
                edits.person = mask
                edits.blur = 0.55
            } catch {
                guard !Task.isCancelled else { return }
                warning = error.localizedDescription
            }
            detecting = false
        }
    }

    @ViewBuilder private var cropTools: some View {
        Picker("比例", selection: $ratio) {
            ForEach(CropRatio.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
        }.onChange(of: ratio) { _, new in
            if new != .free { crop.rect = new.centered(in: pixels) }
        }
        let rect = crop.frame(in: pixels)
        Text("\(Int(rect.width)) × \(Int(rect.height)) px").monospacedDigit()
        HStack {
            Text("水平校正")
            Spacer()
            Button(String(format: "%.1f°", crop.angle)) { crop.angle = 0 }.buttonStyle(.borderless)
        }
        Slider(value: $crop.angle, in: -45...45).accessibilityLabel("水平校正")
        Button("重置裁剪") { crop = PhotoCrop(); ratio = .free }
        Text("在照片上拖出选区，拖动四角缩放，拖动内部移动。固定画布保持原有尺寸。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var brushTools: some View {
        Picker("画笔", selection: $brush) {
            ForEach(BrushStroke.Kind.allCases, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
        }.pickerStyle(.radioGroup).labelsHidden()
        if brush == .ink { ColorPicker("颜色", selection: $color, supportsOpacity: false) }
        Text("笔刷大小  \(Int((diameter*100).rounded()))%")
        Slider(value: $diameter, in: 0.005...0.35).accessibilityLabel("笔刷大小")
        HStack {
            Button("撤销") { if let item = edits.strokes.popLast() { redo.append(item) } }
                .disabled(edits.strokes.isEmpty).keyboardShortcut("z")
            Button("重做") { if let item = redo.popLast() { edits.strokes.append(item) } }
                .disabled(redo.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
            Button("清空") { redo = edits.strokes.reversed(); edits.strokes = [] }.disabled(edits.strokes.isEmpty)
        }
        Text("在完整照片上涂抹，橡皮擦只擦除局部笔迹。切到裁剪可查看选区。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var portraitTools: some View {
        Button(edits.person == nil ? "识别人物并虚化" : "重新识别人物") {
            warning = nil
            detecting = true
        }.disabled(detecting).buttonStyle(.borderedProminent)
        if edits.person != nil {
            Text("虚化强度  \(Int((edits.blur*100).rounded()))%")
            Slider(value: $edits.blur, in: 0...1).accessibilityLabel("虚化强度")
            Button("移除虚化") { edits.person = nil; warning = nil }
        }
        if let warning { Text(warning).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        Text("使用 Mac 本地识别人物，保留清晰的人物轮廓并柔化背景。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func surface(_ size: CGSize) -> some View {
        ZStack {
            if comparing {
                Image(decorative: source, scale: 1).resizable()
            } else if let palette {
                Canvas { graphics, _ in
                    graphics.withCGContext { ctx in
                        if tool == .crop { crop.straighten(ctx, size: size) }
                        palette.draw(in: ctx, size: size, strokes: edits.strokes + (drawing.map { [$0] } ?? []))
                    }
                    if tool == .crop { guides(&graphics, size: size) }
                    if tool == .brush, let p = hovered {
                        let d = diameter * min(size.width, size.height)
                        let ring = Path(ellipseIn: CGRect(x: p.x-d/2, y: p.y-d/2, width: d, height: d))
                        graphics.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
                        graphics.stroke(ring, with: .color(.white), lineWidth: 1)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard tool == .brush else { return }
            if case let .active(point) = phase { hovered = point } else { hovered = nil }
        }
        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
            func normalized(_ point: CGPoint) -> CGPoint {
                CGPoint(x: min(1, max(0, point.x/size.width)), y: min(1, max(0, point.y/size.height)))
            }
            let point = normalized(event.location)
            if tool == .crop {
                if cropDrag == nil { cropDrag = CropDrag(normalized(event.startLocation), rect: crop.rect, display: size) }
                if let drag = cropDrag { crop.rect = drag.moved(to: point, aspect: ratio.normalized(in: pixels)) }
            } else if tool == .brush {
                if drawing == nil {
                    let c = NSColor(color).usingColorSpace(.sRGB) ?? .red
                    drawing = BrushStroke(kind: brush, width: diameter, color: RGBA(c.redComponent,c.greenComponent,c.blueComponent), points: [point])
                } else if drawing?.points.last != point { drawing?.points.append(point) }
            }
        }.onEnded { _ in
            if let drawing { edits.strokes.append(drawing); redo.removeAll() }
            drawing = nil
            cropDrag = nil
        })
    }

    private func guides(_ graphics: inout GraphicsContext, size: CGSize) {
        let area = CGRect(x: crop.rect.minX*size.width, y: crop.rect.minY*size.height,
                          width: crop.rect.width*size.width, height: crop.rect.height*size.height)
        var mask = Path(CGRect(origin: .zero, size: size))
        mask.addRect(area)
        graphics.fill(mask, with: .color(.black.opacity(0.52)), style: FillStyle(eoFill: true))
        var grid = Path()
        for i in 1...2 {
            let x = area.minX + area.width*CGFloat(i)/3, y = area.minY + area.height*CGFloat(i)/3
            grid.move(to: CGPoint(x: x, y: area.minY)); grid.addLine(to: CGPoint(x: x, y: area.maxY))
            grid.move(to: CGPoint(x: area.minX, y: y)); grid.addLine(to: CGPoint(x: area.maxX, y: y))
        }
        graphics.stroke(grid, with: .color(.white.opacity(0.65)), lineWidth: 0.8)
        graphics.stroke(Path(area), with: .color(.white), lineWidth: 2)
        for x in [area.minX, area.maxX] {
            for y in [area.minY, area.maxY] {
                graphics.fill(Path(ellipseIn: CGRect(x: x-6, y: y-6, width: 12, height: 12)), with: .color(.white))
            }
        }
    }
}
