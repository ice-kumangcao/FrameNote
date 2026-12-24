import SwiftUI
import FrameCore

// 访达的一次“打开方式”会带来整组文件。保留系统提供的顺序，只发起一次导入。
@MainActor
final class FrameNoteDelegate: NSObject, NSApplicationDelegate {
    let editor: Editor

    override convenience init() { self.init(editor: Editor()) }

    init(editor: Editor) {
        self.editor = editor
        super.init()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        editor.openFiles(urls)
    }
}

@main
struct FrameNoteApp: App {
    @NSApplicationDelegateAdaptor(FrameNoteDelegate.self) private var delegate

    var body: some Scene {
        Window("FrameNote", id: "editor") {
            EditorView(editor: delegate.editor)
                .frame(minWidth: 850, minHeight: 440)
        }
        .defaultSize(width: 1180, height: 780)
        .commands { EditorCommands(editor: delegate.editor) }
    }
}

private struct EditorCommands: Commands {
    @ObservedObject var editor: Editor

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开图片…") { editor.open() }.keyboardShortcut("o")
            Button("多图拼接…") { editor.open(.collage) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("导出图片…") { editor.showSavePanel() }
                .keyboardShortcut("s").disabled(!editor.canRender)
            Button("复制成品") { editor.copyImage() }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(!editor.canRender)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("剪切") { (NSApp.keyWindow?.firstResponder as? NSTextView)?.cut(nil) }.keyboardShortcut("x")
            Button("拷贝") {
                if let field = NSApp.keyWindow?.firstResponder as? NSTextView { field.copy(nil) }
                else { editor.copyImage() }
            }.keyboardShortcut("c")
            Button("粘贴") {
                editor.pasteCommand(responder: NSApp.keyWindow?.firstResponder)
            }.keyboardShortcut("v")
            Button("全选") { (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil) }
                .keyboardShortcut("a")
        }
        CommandGroup(replacing: .undoRedo) {
            Button("撤销编辑") { editor.undo() }
                .keyboardShortcut("z").disabled(!editor.canUndo)
            Button("重做编辑") { editor.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo)
        }
        CommandMenu("相框") {
            ForEach(BuiltinFrame.available,id:\.self) { frame in
                Button(frame.title) { editor.useArtwork(frame.url,as:.frame) }.disabled(!editor.canExport)
            }
            Button("添加照片到拼图…") { editor.pickPhotos() }
                .disabled(!editor.canExport || editor.availableCells.isEmpty)
            Button("换照片保留布局…") { editor.open(.keepLayout) }.disabled(!editor.canExport)
            Button("导入相框…") { editor.pickImage(.frame) }.disabled(!editor.canExport)
            Button("添加贴纸…") { editor.pickImage(.sticker) }.disabled(!editor.canExport)
            Divider()
            Button("保存模板…") { editor.saveTemplate() }.disabled(!editor.canExport)
            Button("载入模板…") { editor.loadTemplate() }.disabled(!editor.canExport)
            Button("批量导出…") { editor.startBatch() }.disabled(!editor.canRender)
        }
        CommandMenu("文字") {
            Toggle("自动查询照片地点",isOn:Binding(get:{ editor.automaticLookup },set:editor.setAutomaticLookup))
                .disabled(editor.busy != nil || editor.choosingDestination || editor.exportStage != nil)
            Button("拍摄时间与地点水印…") {
                editor.select(nil)
                editor.showInspector = true
                editor.inspector = .watermark
            }.disabled(!editor.canExport)
            Button("添加文字") { editor.addText() }
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(editor.photo == nil)
            Button("复制图层") { editor.duplicateText() }
                .keyboardShortcut("d").disabled(editor.selected == nil)
            Button("删除图层") { editor.deleteText() }.disabled(editor.selected == nil)
        }
        CommandGroup(after: .toolbar) {
            Group {
                Button("放大") { editor.zoom(1.25) }.keyboardShortcut("=")
                Button("缩小") { editor.zoom(0.8) }.keyboardShortcut("-")
                Button("适应窗口") { editor.viewport.setZoom(nil) }.keyboardShortcut("0")
                Button("实际像素") { editor.viewport.setZoom(1) }.keyboardShortcut("1")
            }.disabled(editor.photo == nil)
        }
    }
}

struct EditorView: View {
    @ObservedObject var editor: Editor
    @Environment(\.displayScale) private var density
    private var view: Viewport { editor.canvasViewport }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if editor.photo != nil && editor.showShelf {
                    ShelfView(editor:editor,library:editor.library).frame(width:206)
                    Divider()
                }
                workspace
                if editor.photo != nil && editor.showInspector {
                    Divider()
                    VStack(spacing: 0) {
                        HStack(spacing: 3) {
                            tab(.studio, "相框")
                            tab(.collage, "拼图")
                            tab(.tone, "调色")
                            tab(.sticker, "贴纸")
                            tab(.border, "边框")
                            tab(.text, "文字")
                            tab(.watermark, "水印")
                        }
                        .padding(3).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        if editor.inspector == .text { TextInspector(editor: editor) }
                        else if editor.inspector == .tone { ToneInspector(editor: editor) }
                        else if editor.inspector == .watermark { WatermarkInspector(editor:editor) }
                        else if editor.inspector == .border { BorderInspector(editor:editor) }
                        else { StudioInspector(editor:editor).id(editor.inspector) }
                    }
                        .id(editor.sessionID)
                        .frame(width: 300)
                }
            }
            Divider()
            status
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background(ProblemAlert(library:editor.library))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            editor.cancelFramePreview()
        }
        .disabled(editor.exportStage != nil || editor.busy != nil)
        .overlay {
            if let busy = editor.busy {
                VStack(spacing:14) {
                    ProgressView()
                    Text(busy)
                    if editor.batchTask != nil {
                        Button("停止后续导出") { editor.batchTask?.cancel() }
                    }
                }.padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
            }
        }
        .overlay {
            if let stage = editor.exportStage {
                ZStack {
                    Color.black.opacity(0.12)
                    ExportProgress(editor: editor, stage: stage)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let message = editor.exportMessage {
                Text(message).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4).padding(.bottom, 46).allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if editor.photo != nil {
                    Button { editor.showShelf.toggle() } label: { Label("素材库",systemImage:"sidebar.left") }
                        .help(editor.showShelf ? "隐藏素材库" : "显示素材库")
                }
                Button { editor.open() } label: { Label("打开",systemImage:"folder") }
                    .help("打开图片  ⌘O")
            }
            if editor.photo != nil {
                ToolbarItem(placement: .primaryAction) { zoomMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button { editor.showInspector.toggle() } label: { Label("属性面板",systemImage:"sidebar.right") }
                        .help(editor.showInspector ? "隐藏属性面板" : "显示属性面板")
                }
            }
            ToolbarItem(placement: .primaryAction) { moreMenu }
            if editor.photo != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("导出…") { editor.showSavePanel() }
                        .help("导出 PNG 或 JPEG  ⌘S").disabled(!editor.canRender)
                }
            }
        }
        .alert("无法输出图片", isPresented: Binding(get: { editor.exportError != nil },
                set: { if !$0 { editor.exportError = nil } })) {
            Button("好") { editor.exportError = nil }
        } message: { Text(editor.exportError ?? "") }
        .alert("替换当前图片？", isPresented: Binding(get: { editor.pendingPhoto != nil }, set: { _ in })) {
            Button("取消", role: .cancel) { editor.resolveReplacement(discard: false) }
            Button(editor.replacingPrimary ? "替换主照片" : "放弃编辑并替换", role: .destructive) { editor.resolveReplacement(discard: true) }
        } message: {
            Text(editor.replacingPrimary
                ? "将保留拼图布局、调色和其他照片。当前主照片的编辑尚未导出，替换后无法撤销。"
                : "当前编辑尚未导出。替换后将丢失这些编辑，且无法撤销。")
        }
        .alert("无法导入图片", isPresented: Binding(get: { editor.error != nil },
                set: { if !$0 { editor.error = nil } })) {
            Button("好") { editor.error = nil }
        } message: { Text(editor.error ?? "") }
    }

    private var zoomMenu: some View {
        Menu {
            Button("适应窗口") { editor.viewport.setZoom(nil) }
            Button("实际像素") { editor.viewport.setZoom(1) }
            Divider()
            Button("放大",systemImage:"plus.magnifyingglass") { editor.zoom(1.25) }
                .disabled(view.zoom >= view.maximum)
            Button("缩小",systemImage:"minus.magnifyingglass") { editor.zoom(0.8) }
                .disabled(view.zoom <= view.minimum)
            Divider()
            ForEach([25, 50, 100, 200, 400, 800], id: \.self) { n in
                Button("\(n)%") { editor.viewport.setZoom(CGFloat(n) / 100) }
            }
        } label: {
            Text(String(format:"%.0f%%", view.zoom * 100)).monospacedDigit()
        }.help("缩放比例 · 适应窗口 ⌘0 · 实际像素 ⌘1")
    }

    private var moreMenu: some View {
        Menu {
            Button("粘贴图片",systemImage:"clipboard") { editor.paste() }
            Button("复制成品",systemImage:"doc.on.doc") { editor.copyImage() }
                .disabled(!editor.canRender)
            Divider()
            Button("添加文字",systemImage:"text.badge.plus") { editor.addText() }
                .disabled(!editor.canExport)
            Button("添加照片到拼图…", systemImage: "square.grid.2x2") { editor.pickPhotos() }
                .disabled(!editor.canExport || editor.availableCells.isEmpty)
            Button("换照片保留布局…",systemImage:"arrow.triangle.2.circlepath") { editor.open(.keepLayout) }
                .disabled(!editor.canExport)
            Button("批量导出…",systemImage:"square.and.arrow.up.on.square") { editor.startBatch() }
                .disabled(!editor.canRender)
            Divider()
            Button("恢复原图", systemImage: "arrow.counterclockwise") {
                NSApp.keyWindow?.makeFirstResponder(nil)
                editor.restoreOriginal()
            }
            .disabled(!editor.canRestoreOriginal)
            .help("清除当前照片的所有改动，可按 ⌘Z 撤销")
        } label: {
            Label("更多",systemImage:"ellipsis.circle")
        }.menuIndicator(.hidden).help("更多操作")
    }

    private func tab(_ section: Editor.Inspector, _ title: String) -> some View {
        let active = editor.inspector == section
        return Button {
            editor.finishAction()
            if section == .watermark || section == .collage || section == .tone { editor.select(nil) }
            editor.inspector = section
        } label: {
            HStack(spacing: 6) {
                Text(title).lineLimit(1)
            }
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 26)
            .foregroundStyle(active ? Color.white : .secondary)
            .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var workspace: some View {
        GeometryReader { geo in
            ZStack {
                WorkspaceBackground()
                InteractionSurface(editor: editor)
                if let document = editor.canvasDocument {
                    let previewing = editor.framePreview != nil
                    CanvasPreview(document: document, viewport: view, selection: previewing ? nil : editor.selectedID,
                                  snapX: editor.snapX, snapY: editor.snapY)
                    if !previewing, let sticker = editor.sticker, editor.inspector == .sticker {
                        let box = sticker.rect(view.image)
                        let center = view.canvasPoint(CGPoint(x:box.midX,y:box.midY))
                        Rectangle().stroke(Color.accentColor,style:StrokeStyle(lineWidth:1.5,dash:[5,3]))
                            .frame(width:box.width*view.scale,height:box.height*view.scale)
                            .rotationEffect(.degrees(sticker.rotation)).position(center).allowsHitTesting(false)
                    }
                    if !previewing, document.style.studio.grid != .one,
                       editor.inspector == .collage || editor.inspector == .tone || (editor.dragPhoto && editor.inspector == .studio) {
                        CollageGuides(document: document, viewport: view, cell: editor.cell,
                                      target: editor.swapTarget, dividers: editor.inspector == .collage)
                    }
                } else if !editor.loading {
                    WelcomeView(open: { editor.open() }, collage: { editor.open(.collage) },
                                selectFrame: { editor.open(.frame($0)) })
                }
                if editor.loading {
                    ProgressView().padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                if editor.hovering {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color.accentColor.opacity(0.08))
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .padding(14)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .onChange(of: geo.size, initial: true) { _, size in editor.resize(size, density: density) }
            .onChange(of: density) { _, scale in editor.resize(geo.size, density: scale) }
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            if let photo = editor.photo {
                Label(photo.title, systemImage: "photo").lineLimit(1).truncationMode(.middle)
                Divider().frame(height: 12)
                Text("\(Int(photo.pixels.width)) × \(Int(photo.pixels.height)) px").monospacedDigit().fixedSize()
                if photo.pixels != view.image {
                    Image(systemName: "arrow.right").font(.caption)
                    Text("\(Int(view.image.width)) × \(Int(view.image.height)) px")
                        .monospacedDigit().fixedSize().foregroundStyle(.primary)
                }
                Text(photo.format).fixedSize()
                Spacer()
                if editor.lookingUp { Text("正在查询地点…").foregroundStyle(.secondary) }
                if max(photo.pixels.width, photo.pixels.height) > 8192 { Text("缩略预览") }
                Text("\(editor.style.studio.ppi) PPI")
                if let target = editor.swapTarget {
                    Text(editor.hovering ? "松开替换第 \(target + 1) 格" : "松开与第 \(target + 1) 格换位").foregroundStyle(Color.accentColor)
                } else if editor.framePreview != nil {
                    Text("相框预览 · 点击套用").foregroundStyle(Color.accentColor)
                } else {
                    Text(editor.dragPhoto ? "拖动照片调整构图" : view.manualZoom == nil ? "适应窗口" : "双击切换缩放")
                }
            } else {
                Label("未打开图片", systemImage: "photo")
                Spacer()
                Text("PNG  ·  JPEG  ·  HEIC  ·  TIFF  ·  WebP")
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 18).frame(height: 34)
    }
}

private struct ProblemAlert: View {
    @ObservedObject var library: StudioLibrary
    var body: some View {
        Color.clear.alert("操作未完成", isPresented:Binding(get:{ library.problem != nil },set:{ if !$0 { library.problem = nil } })) {
            Button("好") { library.problem = nil }
        } message: { Text(library.problem ?? "") }
    }
}
