import AppKit
import FrameCore
import UniformTypeIdentifiers

@MainActor
final class Editor: ObservableObject {
    @Published private(set) var document: EditDocument?
    var photo: Photo? { document?.photo }
    var style: CanvasStyle { document?.style ?? CanvasStyle() }
    @Published private(set) var linked = true
    @Published var showInspector = true
    @Published private(set) var sessionID = UUID()
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private let history = UndoManager()
    enum Inspector { case studio, collage, tone, border, sticker, text, watermark }
    let library: StudioLibrary
    @Published var showShelf = true
    @Published private(set) var framePreview: CanvasStyle?
    private var hoveredFrame: FrameChoice?
    private var framePreviewTask: Task<Void, Never>?
    @Published var comparing = false
    @Published var activeCell = 0
    @Published var swapTarget: Int?
    @Published var stickerID: UUID?
    @Published var dragPhoto = false
    @Published var busy: String?
    var batchTask: Task<Void,Error>?
    var cell: Int { min(max(0, activeCell), style.studio.grid.count - 1) }
    var sticker: Sticker? { style.studio.stickers.first { $0.id == stickerID } }
    let placeLookup: PlaceLookup
    @Published private(set) var automaticLookup: Bool
    @Published var loadingNearby = false
    var nearbyTask: Task<Void,Never>?
    var lookupID = UUID()
    @Published var nearbySites: [NearbySite] = []
    @Published private(set) var convertToGCJ: Bool
    var queryCoordinate: PhotoCoordinates? { photo?.capture.mapCoordinate(convertToGCJ:convertToGCJ) }
    @Published var lookupMessage: String?
    @Published var lookingUp = false
    var lookupTask: Task<Void,Never>?
    var manualLookupInProgress = false
    @Published var inspector = Inspector.border
    @Published private(set) var selectedID: UUID?
    @Published var focusRequest: UUID?
    @Published private(set) var snapX = false
    @Published private(set) var snapY = false
    private struct ImportedPhotos {
        let main: Photo
        let extras: [Artwork]
        let frame: CanvasStyle?
        let keepLayout: Bool
    }
    @Published private var pendingImport: ImportedPhotos?
    var replacingPrimary: Bool { pendingImport?.keepLayout == true }
    var pendingPhoto: Photo? { pendingImport?.main }

    var layers: [TextLayer] { document?.layers ?? [] }
    var selected: TextLayer? { layers.first { $0.id == selectedID } }
    private var hasEdits: Bool {
        style != CanvasStyle() || !layers.isEmpty || state.edits != CaptionEdits()
    }
    var canRestoreOriginal: Bool { canExport && hasEdits }
    var modified: Bool {
        hasEdits && !(exported?.sameContent(as: state) ?? false)
    }

    private var exported: State?
    @Published var exportStage: ImageExport.Stage?
    @Published var exportMessage: String?
    @Published var exportError: String?
    @Published var cancelling = false
    @Published var choosingDestination = false
    var exportWorker: Task<Data, Error>?
    var exportID = UUID()
    var exportOptions = ExportOptions()
    var waitingForPlace: Bool { lookingUp && style.studio.watermark?.needsPlaceName == true }
    var canRender: Bool { canExport && !waitingForPlace }
    var canExport: Bool {
        document != nil && busy == nil && !loading && pendingPhoto == nil && exportStage == nil && !choosingDestination
    }

    func markExported(_ snapshot: EditDocument) {
        exported = State(style: snapshot.style, layers: snapshot.layers, selected: nil, edits:snapshot.captionEdits)
    }

    // 历史仅保存可变的编辑参数与对应的选中项，原图在整个会话内共享。
    private struct State {
        var style: CanvasStyle
        var layers: [TextLayer]
        var selected: UUID?
        var edits: CaptionEdits
        func sameContent(as other: State) -> Bool {
            style == other.style && layers == other.layers && edits == other.edits
        }
    }
    private var state: State { State(style: style, layers: layers, selected: selectedID, edits:document?.captionEdits ?? CaptionEdits()) }
    private enum Action { case slider, typing, move }
    private var group: (action: Action, start: State)?
    private var grabOffset: CGPoint?

    @Published var viewport = Viewport(image: CGSize(width: 1, height: 1), canvas: .zero, density: 1)
    @Published var error: String?
    @Published var loading = false
    @Published var hovering = false
    private var request: Task<Void, Never>?
    private let decoder = DispatchQueue(label: "FrameNote.decode", qos: .userInitiated)

    init(library: StudioLibrary? = nil, automaticLookup: Bool? = nil, placeLookup: PlaceLookup? = nil) {
        let store = library ?? StudioLibrary()
        self.library = store
        self.placeLookup = placeLookup ?? PlaceLookup()
        self.automaticLookup = automaticLookup ?? store.meta.automaticLookup ?? true
        self.convertToGCJ = store.meta.convertToGCJ ?? true
        history.groupsByEvent = false
        history.levelsOfUndo = 100
    }

    private func begin(_ action: Action) {
        if group?.action == action { return }
        finishAction()
        group = (action, state)
    }

    func finishAction() {
        guard let original = group?.start else { return }
        group = nil
        grabOffset = nil
        snapX = false
        snapY = false
        if !original.sameContent(as: state) { record(original) }
        else { updateHistory() }
    }

    func beginSlider() { begin(.slider) }
    func endSlider() { if group?.action == .slider { finishAction() } }
    func endTyping() { if group?.action == .typing { finishAction() } }

    private func mutate(_ update: (inout State) -> Void) {
        guard document != nil else { return }
        var next = state
        update(&next)
        guard !next.sameContent(as: state) else { return }
        if group == nil { record(state) }
        else { canUndo = true; canRedo = false }
        apply(next)
    }

    func change(_ update: (inout CanvasStyle) -> Void) {
        endTyping()
        guard let document else { return }
        let startingLayers = group?.start.layers ?? layers
        mutate { value in
            update(&value.style)
            let old = document.layout.size
            if (document.style.studio.mode == .originalCollage || value.style.studio.mode == .originalCollage),
               value.style.studio.outputSize(for: document.photo.pixels) != old {
                value.style.resizeLayout(from: old, pixels: document.photo.pixels, previous: document.style)
                value.layers = document.layers(for: value.style)
                return
            }
            // 收窄留白时避免图注消失，拖回原宽度时恢复拖动前的位置。
            let size = CanvasLayout(pixels: document.photo.pixels, style: value.style).size
            for i in value.layers.indices where startingLayers.indices.contains(i) {
                let p = startingLayers[i].position
                let inset = value.layers[i].fontSize / 2
                value.layers[i].position.x = p.x > size.width ? max(size.width / 2, size.width - inset) : p.x
                value.layers[i].position.y = p.y > size.height ? max(size.height / 2, size.height - inset) : p.y
            }
        }
    }

    func editCaption(typing: Bool = false, _ update: (inout CaptionEdits) -> Void) {
        if typing { begin(.typing) } else { finishAction() }
        mutate { update(&$0.edits) }
    }

    func select(_ id: UUID?, edit: Bool = false) {
        finishAction()
        selectedID = id
        stickerID = nil
        focusRequest = edit ? id : nil
        if id != nil {
            inspector = .text
            if edit { showInspector = true }
        }
    }

    func addText() {
        guard let document else { return }
        finishAction()
        let size = document.layout.size
        let margin = CGFloat(style.margins.bottom)
        let fontSize = max(1, (min(size.width, size.height) / 16).rounded())
        let caption = margin >= fontSize * 1.35
        var point = CGPoint(x: size.width / 2, y: caption ? size.height - margin / 2 : size.height / 2)
        if viewport.manualZoom != nil && !CGRect(origin: .zero, size: viewport.canvas).contains(viewport.canvasPoint(point)) {
            point = viewport.documentPoint(CGPoint(x: viewport.canvas.width / 2, y: viewport.canvas.height / 2))
        }
        var layer = TextLayer(content: "添加文字", position: point)
        layer.fontSize = fontSize
        let bg = style.background
        let dark = bg.alpha > 0.5 && bg.red * 0.3 + bg.green * 0.6 + bg.blue * 0.1 < 0.5
        layer.color = caption && !dark ? .black : .white
        mutate { $0.layers.append(layer); $0.selected = layer.id }
        select(layer.id, edit: true)
    }

    func updateText(_ update: (inout TextLayer) -> Void) {
        endTyping()
        guard let index = layers.firstIndex(where: { $0.id == selectedID }) else { return }
        mutate { update(&$0.layers[index]) }
    }

    func typeText(_ text: String, in id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }), selectedID == id else { return }
        begin(.typing)
        mutate { $0.layers[index].content = text }
    }

    func duplicateText() {
        guard var copy = selected?.duplicate() else { return }
        finishAction()
        let delta = max(1, copy.fontSize * 0.7)
        copy.position.x += copy.position.x + delta < viewport.image.width ? delta : -delta
        copy.position.y += copy.position.y + delta < viewport.image.height ? delta : -delta
        copy.position = bounded(copy.position)
        mutate { $0.layers.append(copy); $0.selected = copy.id }
        select(copy.id)
    }

    func deleteText() {
        guard let index = layers.firstIndex(where: { $0.id == selectedID }) else { return }
        finishAction()
        focusRequest = nil
        mutate { value in
            value.layers.remove(at: index)
            value.selected = value.layers.isEmpty ? nil : value.layers[min(index, value.layers.count - 1)].id
        }
    }

    func reorder(_ step: Int) {
        guard let i = layers.firstIndex(where: { $0.id == selectedID }),
              layers.indices.contains(i + step) else { return }
        finishAction()
        mutate { $0.layers.swapAt(i, i + step) }
    }

    func beginMove(at point: CGPoint) {
        guard let selected else { return }
        begin(.move)
        let doc = viewport.documentPoint(point)
        grabOffset = CGPoint(x: selected.position.x - doc.x, y: selected.position.y - doc.y)
    }

    private func bounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(viewport.image.width, max(0, p.x)), y: min(viewport.image.height, max(0, p.y)))
    }

    func moveText(to point: CGPoint, snap: Bool) {
        guard let offset = grabOffset else { return }
        let doc = viewport.documentPoint(point)
        let x = doc.x + offset.x, y = doc.y + offset.y
        let midX = viewport.image.width / 2, midY = viewport.image.height / 2
        snapX = snap && abs(x - midX) * viewport.scale <= 5
        snapY = snap && abs(y - midY) * viewport.scale <= 5
        let position = bounded(CGPoint(x: snapX ? midX : x, y: snapY ? midY : y))
        updateText { $0.position = position }
    }

    func nudge(dx: CGFloat, dy: CGFloat) {
        guard let selected else { return }
        let p = bounded(CGPoint(x: selected.position.x + dx, y: selected.position.y + dy))
        updateText { $0.position = p }
    }

    func setLinked(_ enabled: Bool) {
        linked = enabled
        if enabled { change { $0.margins = Margins(all: $0.margins.top) } }
    }

    func resetStyle() {
        finishAction()
        change { style in let keep = style.studio; style = CanvasStyle(); style.studio = keep }
        linked = true
    }

    func restoreOriginal() {
        guard canRestoreOriginal else { return }
        finishAction()
        // 避免未完成的手动查询在恢复后重新写入地点。
        if manualLookupInProgress { stopPlaceLookup() }
        lookupMessage = nil
        mutate { state in
            state = State(style: CanvasStyle(), layers: [], selected: nil, edits: CaptionEdits())
        }
        focusRequest = nil
        activeCell = 0
        dragPhoto = false
        linked = true
        inspector = .border
        viewport.setZoom(nil)
    }

    private func apply(_ value: State) {
        guard var current = document else { return }
        cancelFramePreview()
        current.style = value.style
        current.layers = value.layers
        current.captionEdits = value.edits
        // 撤销其他编辑时，不能把之前坐标查到的地名带回来。
        if let point = value.edits.lookupCoordinate, point != queryCoordinate {
            current.captionEdits.useLookup(nil,at:nil)
        }
        selectedID = value.selected
        document = current
        if sticker == nil { stickerID = nil }
        if !value.style.margins.uniform { linked = false }
        var updated = viewport
        updated.image = current.layout.size
        updated.move(by: .zero)
        viewport = updated
    }

    private func record(_ previous: State) {
        let needsGroup = !history.isUndoing && !history.isRedoing
        if needsGroup { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self) { editor in
            editor.record(editor.state)
            editor.apply(previous)
        }
        if needsGroup {
            history.endUndoGrouping()
            updateHistory()
        }
    }

    private func updateHistory() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    func undo() {
        finishAction()
        history.undo()
        updateHistory()
    }

    func redo() {
        finishAction()
        history.redo()
        updateHistory()
    }

    enum OpenMode {
        case standard, collage, frame(BuiltinFrame), keepLayout
    }

    func open(_ mode: OpenMode = .standard) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Photo.supportedTypes
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "打开"
        switch mode {
        case .standard, .frame:
            panel.message = "选择一张图片，或多选 2–9 张自动拼图。"
        case .collage:
            panel.message = "按住 ⌘ 选择 2–9 张图片，第一张作为主照片。"
            panel.prompt = "开始拼图"
        case .keepLayout:
            panel.allowsMultipleSelection = false
        }
        panel.begin { [weak self] result in
            if result == .OK { self?.openFiles(panel.urls, mode: mode) }
        }
    }

    func openFiles(_ urls: [URL], mode: OpenMode = .standard) {
        guard let first = urls.first else { return }
        let rest = Array(urls.dropFirst())
        switch mode {
        case .keepLayout:
            load(.file(first), keep: true)
        case .frame(let frame):
            load(.file(first), frame: frame, additional: rest)
        case .collage where rest.isEmpty:
            error = "拼图需要至少两张照片。请按住 ⌘ 多选图片。"
        case .standard, .collage:
            load(.file(first), additional: rest)
        }
    }

    func pasteCommand(responder: NSResponder?, board: NSPasteboard = .general) {
        if let field = responder as? NSTextView {
            // 文字输入期间只交给系统文本控件处理，不触发换图。
            endTyping()
            _ = field.readSelection(from: board, type: .string)
            endTyping()
        } else {
            paste(from: board)
        }
    }

    func paste(from board: NSPasteboard = .general) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            openFiles(urls)
            return
        }
        for type in Self.imageTypes {
            if let data = board.data(forType: type) {
                load(.clipboard(data))
                return
            }
        }
        error = PhotoError.empty.localizedDescription
    }

    static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"),
        .init("public.heic"), .init("public.heif"), .init("org.webmproject.webp"), .init("com.compuserve.gif")]

    func load(_ input: PhotoInput, keep: Bool = false, confirmReplacement: Bool = false,
              frame: BuiltinFrame? = nil, additional: [URL] = []) {
        guard busy == nil && exportStage == nil && !choosingDestination else { return }
        cancelFramePreview()
        pendingImport = nil
        request?.cancel()
        guard additional.count < GridMode.limit else {
            loading = false
            error = "拼图最多支持 9 张照片，请重新选择。"
            return
        }
        loading = true
        error = nil
        request = Task { [weak self, decoder] in
            guard !Task.isCancelled else { return }
            do {
                let image: Photo = try await withCheckedThrowingContinuation { continuation in
                    decoder.async { continuation.resume(with: Result { try Photo(input) }) }
                }
                let extras = try await Self.decodeExtras(additional, on: decoder)
                try Task.checkCancellation()
                var initialFrame: CanvasStyle?
                if let frame {
                    initialFrame = try await FrameChoice.artwork(frame.url).preview(on: CanvasStyle(), pixels: image.pixels)
                }
                guard !Task.isCancelled, let self else { return }
                loading = false
                let photos = ImportedPhotos(main: image, extras: extras, frame: initialFrame, keepLayout: keep)
                if modified && (!keep || confirmReplacement) { pendingImport = photos }
                else { openImported(photos) }
            } catch {
                guard !Task.isCancelled, let self else { return }
                loading = false
                self.error = error.localizedDescription
            }
        }
    }

    func resolveReplacement(discard: Bool) {
        guard let pendingImport else { return }
        self.pendingImport = nil
        if discard { openImported(pendingImport) }
    }

    private func openImported(_ photos: ImportedPhotos) {
        if photos.keepLayout, let old = document {
            let recipe = FrameTemplate(old)
            replace(with: photos.main)
            applyTemplate(recipe, others: old.style.studio.others)
            return
        }
        replace(with: photos.main)
        if let frame = photos.frame { applyFrame(frame) }
        if !photos.extras.isEmpty {
            insertPhotos(photos.extras)
        } else if photos.frame == nil, library.meta.reuse == true, let file = library.meta.lastTemplate {
            useArtwork(library.root.appendingPathComponent(Shelf.template.rawValue).appendingPathComponent(file),as:.template)
        }
    }

    private static func decodeExtras(_ urls: [URL], on decoder: DispatchQueue) async throws -> [Artwork] {
        var photos = [Artwork]()
        for url in urls {
            try Task.checkCancellation()
            let picture: Artwork = try await withCheckedThrowingContinuation { continuation in
                decoder.async {
                    continuation.resume(with: Result { try autoreleasepool { try Artwork(collageFile: url) } })
                }
            }
            photos.append(picture)
        }
        return photos
    }

    func addPhotos(_ urls: [URL], replacing index: Int? = nil) {
        guard canExport, !urls.isEmpty else { return }
        if let index {
            guard urls.count == 1, (0..<style.studio.grid.count).contains(index) else { return }
            if index == style.studio.primaryIndex { load(.file(urls[0]), keep: true, confirmReplacement: true); return }
        } else if urls.count > availableCells.count {
            error = "拼图最多支持 9 张照片，还可以添加 " + String(availableCells.count) + " 张。"
            return
        }
        cancelFramePreview()
        finishAction()
        let session = sessionID, original = style.studio
        loading = true
        error = nil
        request = Task { [weak self, decoder] in
            do {
                let photos = try await Self.decodeExtras(urls, on: decoder)
                guard !Task.isCancelled, let self else { return }
                loading = false
                guard sessionID == session, style.studio == original else {
                    self.error = "拼图已更改，请重新添加照片。"
                    return
                }
                insertPhotos(photos, replacing: index)
            } catch {
                guard !Task.isCancelled, let self else { return }
                loading = false
                self.error = error.localizedDescription
            }
        }
    }

    private func replace(with photo: Photo) {
        cancelFramePreview()
        finishAction()
        stopPlaceLookup()
        nearbySites = []
        lookupMessage = nil
        exported = nil
        exportMessage = nil
        history.removeAllActions()
        updateHistory()
        linked = true
        selectedID = nil
        activeCell = 0
        dragPhoto = false
        stickerID = nil
        focusRequest = nil
        inspector = .border
        swapTarget = nil
        comparing = false
        sessionID = UUID()
        document = EditDocument(photo: photo)
        viewport.image = photo.pixels
        viewport.setZoom(nil)
        startAutomaticLookup()
    }

    func setAutomaticLookup(_ value: Bool) {
        guard automaticLookup != value else { return }
        automaticLookup = value
        library.meta.automaticLookup = value
        library.save()
        stopPlaceLookup()
        lookupMessage = nil
        if value { startAutomaticLookup() }
    }

    func stopPlaceLookup() {
        lookupID = UUID()
        manualLookupInProgress = false
        lookupTask?.cancel()
        lookupTask = nil
        nearbyTask?.cancel()
        nearbyTask = nil
        loadingNearby = false
        lookingUp = false
    }

    private func startAutomaticLookup() {
        guard automaticLookup, let coordinate = queryCoordinate else { return }
        let token = lookupID, session = sessionID
        let service = placeLookup
        lookingUp = true
        lookupTask = Task { [weak self] in
            let place = await service.place(for:coordinate)
            guard let self, session == sessionID, token == lookupID, !Task.isCancelled else { return }
            // Keep background results out of the undo stack and unsaved-edit checks.
            document?.automaticPlace = place
            lookingUp = false
            lookupTask = nil
            if place == nil { lookupMessage = "未查到地名，已保留原图信息。可重试或手填。" }
            loadNearbyIfNeeded()
        }
    }

    func setConvertToGCJ(_ value: Bool) {
        guard value != convertToGCJ else { return }
        let previous = queryCoordinate
        convertToGCJ = value
        library.meta.convertToGCJ = value
        library.save()
        guard previous != queryCoordinate else { return }
        stopPlaceLookup()
        nearbySites = []
        lookupMessage = nil
        document?.automaticPlace = nil
        document?.captionEdits.useLookup(nil,at:nil)
        startAutomaticLookup()
    }

    func applyTemplate(_ template:FrameTemplate, others:[Artwork?]? = nil) {
        guard let photo else { return }
        finishAction()
        select(nil)
        mutate { state in
            let previous = state.style.studio
            let photos = others ?? previous.others
            let keep = others != nil || template.style.studio.grid != .one
            state.style = template.resolvedStyle(for: photo.pixels, others: keep ? photos : nil)
            // 加载通用模板时，主照片可能换格。按附图在 others 中的位置保留各自的笔迹。
            if others == nil {
                let studio = state.style.studio
                for i in studio.placements.indices {
                    let oldIndex: Int
                    if let slot = studio.extraIndex(at: i) {
                        guard studio.extra(at: i) != nil else { continue }
                        oldIndex = slot < previous.primaryIndex ? slot : slot + 1
                    } else { oldIndex = previous.primaryIndex }
                    state.style.studio.placements[i].retouch = previous.placements[oldIndex].retouch
                }
            }
            let size = CanvasLayout(pixels:photo.pixels,style:state.style).size
            state.layers = template.resolved(for:photo,size:size)
        }
        activeCell = style.studio.primaryIndex
        inspector = style.studio.grid == .one ? .studio : .collage
        dragPhoto = true
        viewport.setZoom(nil)
    }

    func hoverFrame(_ choice: FrameChoice, inside: Bool) {
        guard inside else {
            // 旧按钮的离开事件可能晚于新按钮的进入事件。
            if hoveredFrame == choice { cancelFramePreview() }
            return
        }
        guard canExport, let pixels = photo?.pixels, hoveredFrame != choice else { return }
        cancelFramePreview()
        hoveredFrame = choice
        let session = sessionID, base = style
        framePreviewTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(130))
                let preview = try await choice.preview(on: base, pixels: pixels)
                guard let self, !Task.isCancelled, session == sessionID,
                      hoveredFrame == choice, canExport else { return }
                framePreview = preview
            } catch {
                // 悬停读取失败时保留原画布，仅在用户点击后报告素材错误。
                guard let self, !Task.isCancelled, session == sessionID, hoveredFrame == choice else { return }
                cancelFramePreview()
            }
        }
    }

    func cancelFramePreview() {
        framePreviewTask?.cancel()
        framePreviewTask = nil
        hoveredFrame = nil
        if framePreview != nil { framePreview = nil }
    }

    func takeFramePreview(for choice: FrameChoice) -> CanvasStyle? {
        defer { cancelFramePreview() }
        return hoveredFrame == choice ? framePreview : nil
    }

    // 画布模式和图层位置属于同一次编辑，撤销时一起还原。
    func changeLayout(_ update: (inout CanvasStyle) -> Void) {
        guard let document else { return }
        finishAction()
        mutate { state in
            update(&state.style)
            state.layers = document.layers(for: state.style)
        }
        dragPhoto = style.studio.grid != .one || style.studio.overlay != nil || style.studio.mode == .fixed
        viewport.setZoom(nil)
    }

    func removeFrame() {
        changeLayout { style in
            style.studio.overlay = nil
            style.margins = Margins()
            if style.studio.canvas == nil && style.studio.mode != .originalCollage { style.studio.sizing = .original }
        }
    }

    func resizeCanvas(_ target: CGSize, ppi: Int? = nil) {
        setCanvasMode(.fixed, fixed: target, ppi: ppi)
    }

    func setCanvasMode(_ mode: CanvasMode, fixed: CGSize? = nil, ppi: Int? = nil) {
        guard let document else { return }
        let old = document.layout.size
        changeLayout { style in
            let previous = style.studio.mode
            if let ppi { style.studio.ppi = ppi }
            if style.studio.extendsEdges { style.studio.extendEdges = true }
            style.studio.sizing = mode
            style.studio.canvas = mode == .fixed ? (fixed ?? old) : nil
            // 固定当前尺寸时，保留由各张原图计算出的不等分比例。
            if previous == .originalCollage && mode == .fixed && style.studio.partition == nil {
                let plan = document.style.studio.plan(in: document.layout.image.size, primary: document.photo.pixels)
                if plan != style.studio.plan(in: fixed ?? old) { style.studio.partition = plan }
            }
            // 普通边框在内收和外扩间切换时保留输入的像素值。
            if previous != .expanded || mode != .original {
                style.resizeLayout(from: old, pixels: document.photo.pixels, previous: document.style)
            }
        }
    }

    func zoom(_ factor: CGFloat) {
        viewport.setZoom(viewport.zoom * factor)
    }

    func resize(_ size: CGSize, density: CGFloat) {
        var updated = viewport
        updated.canvas = size
        updated.density = density
        updated.move(by: .zero)
        viewport = updated
    }
}
