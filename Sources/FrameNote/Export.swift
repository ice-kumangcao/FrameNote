import AppKit
import SwiftUI
import FrameCore
import UniformTypeIdentifiers

@MainActor
final class ExportSettings: ObservableObject {
    @Published var options: ExportOptions
    weak var panel: NSSavePanel?

    init(_ options: ExportOptions) { self.options = options }

    func setFormat(_ format: ExportOptions.Format) {
        options.format = format
        guard let panel else { return }
        let name = panel.nameFieldStringValue as NSString
        let stem = ["png", "jpg", "jpeg"].contains(name.pathExtension.lowercased())
            ? name.deletingPathExtension : String(name)
        panel.allowedContentTypes = format == .png ? [.png] : [.jpeg]
        panel.nameFieldStringValue = stem + (format == .png ? ".png" : ".jpg")
    }
}

struct ExportAccessory: View {
    @ObservedObject var settings: ExportSettings
    let document: EditDocument
    var batch = false
    private var jpeg: Bool { settings.options.format == .jpeg }

    var body: some View {
        HStack(spacing: 18) {
            VStack(spacing: 8) {
                ZStack {
                    if jpeg { settings.options.matte.color }
                    else { TransparencyGrid() }
                    Canvas { graphics, size in
                        graphics.withCGContext { ctx in
                            let scale = size.width / document.layout.size.width
                            ctx.scaleBy(x: scale, y: scale)
                            CanvasRenderer.draw(document.photo.preview, pixels: document.photo.pixels,
                                                style: document.style, layers: document.layers, watermark: document.watermarkLines, in: ctx)
                        }
                    }
                }
                .aspectRatio(document.layout.size.width / document.layout.size.height, contentMode: .fit)
                .overlay(Rectangle().stroke(.primary.opacity(0.12)))
                .frame(width: 144, height: 102)
                if batch && [.original, .originalCollage, .expanded, .highResolution].contains(document.style.studio.mode) {
                    Text(document.style.studio.modeTitle + " · 逐张计算").font(.caption)
                } else {
                    Text("\(Int(document.layout.size.width)) × \(Int(document.layout.size.height)) px")
                        .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider().frame(height: 124)
            VStack(alignment: .leading, spacing: 12) {
                Picker("格式", selection: Binding(get: { settings.options.format }, set: settings.setFormat)) {
                    Text("PNG").tag(ExportOptions.Format.png)
                    Text("JPEG").tag(ExportOptions.Format.jpeg)
                }.pickerStyle(.segmented)
                if jpeg {
                    HStack {
                        Text("质量")
                        Slider(value: Binding(get: { Double(settings.options.quality) },
                                              set: { settings.options.quality = Int($0.rounded()) }),
                               in: 1...100).accessibilityLabel("JPEG 质量")
                        Text("\(settings.options.quality)%").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                    HStack {
                        ColorPicker("透明区域底色", selection: Binding(get: { settings.options.matte.color }, set: {
                            guard let color = NSColor($0).usingColorSpace(.sRGB) else { return }
                            settings.options.matte = RGBA(color.redComponent, color.greenComponent, color.blueComponent)
                        }), supportsOpacity: false)
                        Spacer()
                        Button("白色") { settings.options.matte = .white }
                        Button("黑色") { settings.options.matte = .black }
                    }.controlSize(.small)
                } else {
                    Text("无损压缩，保留透明区域。").foregroundStyle(.secondary)
                }
                if !batch, let warning = document.resolutionWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("完整画布  ·  sRGB  ·  8 位").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(width: 246)
        }.padding(.horizontal, 12).frame(width: 460, height: 158)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

extension Editor {
    func showSavePanel() {
        guard canRender, let window = NSApp.keyWindow else { return }
        cancelFramePreview()
        window.makeFirstResponder(nil)
        finishAction()
        guard let document else { return }
        let panel = NSSavePanel()
        panel.title = "导出图片"
        panel.prompt = "导出"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        panel.nameFieldStringValue = (document.photo.title as NSString).deletingPathExtension + "-FrameNote"
        let settings = ExportSettings(exportOptions)
        settings.panel = panel
        settings.setFormat(exportOptions.format)
        let accessory = NSHostingView(rootView: ExportAccessory(settings: settings, document: document))
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        choosingDestination = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self else { return }
            choosingDestination = false
            guard result == .OK, let url = panel.url else { return }
            exportOptions = settings.options
            startExport(.file(url), options: settings.options)
        }
    }

    func copyImage(to board: NSPasteboard = .general) {
        guard canRender else { return }
        NSApp?.keyWindow?.makeFirstResponder(nil)
        startExport(.clipboard(board), options: ExportOptions())
    }

    enum Destination {
        case file(URL)
        case clipboard(NSPasteboard)
    }

    func startExport(_ target: Destination, options: ExportOptions) {
        guard canRender, let snapshot = document else { return }
        cancelFramePreview()
        finishAction()
        exportError = nil
        exportMessage = nil
        cancelling = false
        let token = UUID()
        exportID = token
        let job = ImageExport(snapshot, options: options)
        let path: URL?
        if case .file(let url) = target { path = url } else { path = nil }
        exportStage = .reading
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
            if let path { try job.checkDestination(path) }
            return try job.data { phase in
                Task { @MainActor [weak self] in
                    guard let self, exportID == token, let current = exportStage,
                          phase.rawValue > current.rawValue else { return }
                    exportStage = phase
                }
            }
        }
        exportWorker = worker
        Task {
            defer {
                exportStage = nil
                exportWorker = nil
                cancelling = false
            }
            do {
                let bytes = try await worker.value
                guard !worker.isCancelled else { throw CancellationError() }
                // 开始最终写入后禁止取消，避免界面报告与文件实际状态不符。
                exportStage = .writing
                switch target {
                case .file(let url):
                    try await Task.detached(priority: .userInitiated) { try job.write(bytes, to: url) }.value
                    markExported(snapshot)
                    exportMessage = "已导出 " + url.lastPathComponent
                case .clipboard(let board):
                    let item = NSPasteboardItem()
                    guard item.setData(bytes, forType: .png) else { throw ExportError.clipboard }
                    board.clearContents()
                    guard board.writeObjects([item]) else { throw ExportError.clipboard }
                    exportMessage = "已复制完整图片"
                }
            } catch is CancellationError {
                exportMessage = "已取消"
            } catch {
                exportError = error.localizedDescription
            }
            Task {
                try? await Task.sleep(for: .seconds(4))
                if exportID == token { exportMessage = nil }
            }
        }
    }

    func cancelExport() {
        guard let worker = exportWorker, exportStage != .writing else { return }
        cancelling = true
        worker.cancel()
    }
}

struct ExportProgress: View {
    @ObservedObject var editor: Editor
    let stage: ImageExport.Stage
    var body: some View {
        VStack(spacing: 14) {
            Text(editor.cancelling ? "正在取消…" : ["读取原图…", "合成图片…", "编码图片…", "写入成品…"][stage.rawValue])
                .font(.headline)
            ProgressView(value: Double(stage.rawValue + 1), total: 4)
            Button("取消", action: editor.cancelExport).disabled(editor.cancelling || stage == .writing)
        }
        .padding(24).frame(width: 250)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 3)
    }
}
