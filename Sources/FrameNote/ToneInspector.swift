import SwiftUI
import FrameCore

struct ToneInspector: View {
    @ObservedObject var editor: Editor
    @ViewState private var tool: PhotoTool?
    private var count: Int { editor.style.studio.grid.count }
    private var tone: PhotoTone { editor.style.studio.placements[editor.cell].tone ?? PhotoTone() }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(count > 1 ? "调色 · 第 \(editor.cell + 1) 格" : "照片调色").font(.headline)
                Spacer()
                Button(action: editor.undo) { Image(systemName: "arrow.uturn.backward") }.disabled(!editor.canUndo)
                Button(action: editor.redo) { Image(systemName: "arrow.uturn.forward") }.disabled(!editor.canRedo)
            }.buttonStyle(.borderless).padding(.horizontal, 14).frame(height: 38)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if count > 1 {
                        PhotoStrip(editor: editor)
                        Text("点照片单独调色，拖动缩略图可换位。").font(.caption).foregroundStyle(.secondary)
                        Divider()
                    }
                    if let source = editor.editingImage {
                        HStack {
                            Button {
                                editor.finishAction()
                                editor.setTone(.automatic(source))
                            } label: { Label("自动调色", systemImage: "wand.and.stars") }
                                .buttonStyle(.borderedProminent)
                            Spacer()
                            CompareControl(pressed: $editor.comparing)
                                .help("暂时隐藏当前照片的调色和局部修饰，保持构图")
                        }
                        HStack(spacing: 6) {
                            ForEach(PhotoTool.allCases) { choice in
                                Button {
                                    editor.finishAction()
                                    tool = choice
                                } label: { Label(choice.rawValue, systemImage: choice.symbol).lineLimit(1) }
                            }
                        }.disabled(!editor.canExport)
                        Divider()
                        FilterStrip(editor: editor, source: source)
                        Divider()
                    }
                    Label("光线", systemImage: "sun.max").fontWeight(.medium)
                    adjustment("曝光", \.exposure, -2...2)
                    adjustment("亮度", \.brightness)
                    adjustment("对比度", \.contrast)
                    adjustment("高光", \.highlights)
                    adjustment("阴影", \.shadows)
                    Divider()
                    Label("色彩", systemImage: "paintpalette").fontWeight(.medium)
                    adjustment("饱和度", \.saturation)
                    adjustment("色温", \.warmth)
                    adjustment("色调", \.tint)
                    Divider()
                    Label("细节", systemImage: "triangle").fontWeight(.medium)
                    adjustment("锐化", \.sharpness, 0...1)
                    adjustment("暗角", \.vignette, 0...1)
                    adjustment("颗粒", \.grain, 0...1)
                    Divider()
                    HStack {
                        Button("重置调色") { editor.finishAction(); editor.setTone(PhotoTone()) }
                            .disabled(tone == PhotoTone())
                        Spacer()
                        if count > 1 {
                            Button("应用到全部照片", action: editor.applyToneToAll)
                        }
                    }
                }.padding(14).controlSize(.small)
            }
        }.background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $tool) { tool in
            if let image = editor.editingImage, let doc = editor.document {
                PhotoWorkshop(editor: editor, source: image, doc: doc, tool: tool)
            }
        }
    }

    private func adjustment(_ title: String, _ key: WritableKeyPath<PhotoTone, CGFloat>,
                            _ range: ClosedRange<CGFloat> = -1...1) -> some View {
        let value = Binding(get: { tone[keyPath: key] }, set: { newValue in
            var next = tone
            next[keyPath: key] = (newValue * 100).rounded() / 100
            editor.setTone(next)
        })
        return HStack(spacing: 6) {
            Text(title).frame(width: 40, alignment: .leading)
            Slider(value: value, in: range) { active in
                if active { editor.beginSlider() } else { editor.endSlider() }
            }
            .accessibilityLabel(title)
            Button {
                editor.finishAction()
                value.wrappedValue = 0
            } label: {
                Text(key == \.exposure ? String(format: "%.2f", value.wrappedValue)
                     : "\(Int((value.wrappedValue * 100).rounded()))")
                    .monospacedDigit().frame(width: 38, alignment: .trailing)
            }.buttonStyle(.borderless).help("重置" + title)
        }
    }
}
