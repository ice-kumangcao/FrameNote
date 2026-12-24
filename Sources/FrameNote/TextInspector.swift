import SwiftUI
import FrameCore

struct TextInspector: View {
    @ObservedObject var editor: Editor
    private static let families = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button(action: editor.addText) { Label("添加文字", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                Spacer()
                icon("arrow.uturn.backward", "撤销", editor.undo).disabled(!editor.canUndo)
                icon("arrow.uturn.forward", "重做", editor.redo).disabled(!editor.canRedo)
            }.padding(.horizontal, 16).padding(.bottom, 10).padding(.top, 3)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if !editor.layers.isEmpty { layerControls }
                    if let layer = editor.selected {
                        LayerInput(editor: editor, layer: layer)
                            .frame(height: 70)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.25)))
                            .id(layer.id)
                        Divider()
                        typography(layer)
                        Divider()
                        placement(layer)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "textformat").font(.largeTitle)
                            Text(editor.layers.isEmpty ? "添加文字后可拖动定位" : "从列表或画布选择文字")
                            Text("双击画布上的文字即可编辑").font(.callout)
                        }.foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                    }
                }.padding(16)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func icon(_ image: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image).frame(width: 17, height: 18) }
            .buttonStyle(.borderless).help(title).accessibilityLabel(title)
    }

    private var layerControls: some View {
        let layers = editor.layers
        let index = layers.firstIndex { $0.id == editor.selectedID }
        return HStack(spacing: 9) {
            Menu {
                ForEach(Array(layers.reversed())) { item in
                    Button { editor.select(item.id) } label: {
                        let name = item.content.isEmpty ? "空白文字" : String(item.content.prefix(32))
                        if item.id == editor.selectedID { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                }
            } label: {
                Text(index.map { "图层 \($0 + 1) / \(layers.count)" } ?? "选择图层")
            }.frame(maxWidth: .infinity)
            icon("arrow.up", "上移一层") { editor.reorder(1) }.disabled(index == nil || index == layers.count - 1)
            icon("arrow.down", "下移一层") { editor.reorder(-1) }.disabled(index == nil || index == 0)
            icon("plus.square.on.square", "复制图层  ⌘D", editor.duplicateText).disabled(index == nil)
            icon("trash", "删除图层", editor.deleteText).disabled(index == nil)
        }
    }

    private func binding<T>(_ layer: TextLayer, _ key: WritableKeyPath<TextLayer, T>) -> Binding<T> {
        Binding(get: { layer[keyPath: key] }, set: { new in
            guard editor.selectedID == layer.id else { return }
            editor.updateText { $0[keyPath: key] = new }
        })
    }

    @ViewBuilder private func typography(_ layer: TextLayer) -> some View {
        HStack(spacing: 8) {
            Picker("字体", selection: binding(layer, \.family)) {
                ForEach(Self.families, id: \.self) { family in Text(family).tag(family) }
                if !Self.families.contains(layer.family) { Text(layer.family).tag(layer.family) }
            }.labelsHidden().frame(maxWidth: .infinity)
            Toggle(isOn: binding(layer, \.bold)) { Image(systemName: "bold") }.toggleStyle(.button).help("粗体")
            Toggle(isOn: binding(layer, \.italic)) { Image(systemName: "italic") }.toggleStyle(.button).help("斜体")
        }
        let upper = max(120, min(1024, Int(editor.viewport.image.width / 5)))
        adjustment("字号", unit: "px", value: binding(layer, \.fontSize), range: 1...upper, limit: 8192)
        HStack {
            ColorPicker("颜色", selection: Binding(get: { layer.color.color }, set: { new in
                guard let color = NSColor(new).usingColorSpace(.sRGB), layer.id == editor.selectedID else { return }
                editor.updateText {
                    $0.color = RGBA(color.redComponent, color.greenComponent, color.blueComponent, $0.color.alpha)
                }
            }), supportsOpacity: false)
            Spacer()
            Picker("段落对齐", selection: binding(layer, \.alignment)) {
                Image(systemName: "text.alignleft").tag(ParagraphAlignment.left)
                Image(systemName: "text.aligncenter").tag(ParagraphAlignment.center)
                Image(systemName: "text.alignright").tag(ParagraphAlignment.right)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 126).help("多行文字的段落对齐方式")
        }
        adjustment("不透明度", unit: "%", value: Binding(
            get: { layer.color.alpha * 100 },
            set: { value in editor.updateText { $0.color.alpha = value / 100 } }), range: 0...100)
        adjustment("旋转", unit: "°", value: binding(layer, \.rotation), range: -180...180)
    }

    private func adjustment(_ label: String, unit: String, value: Binding<CGFloat>,
                            range: ClosedRange<Int>, limit: Int? = nil) -> some View {
        HStack(spacing: 4) {
            Text(label).frame(width: 55, alignment: .leading)
            Slider(value: Binding(get: { min(CGFloat(range.upperBound), value.wrappedValue) },
                                  set: { value.wrappedValue = $0.rounded() }),
                   in: CGFloat(range.lowerBound)...CGFloat(range.upperBound)) { active in
                if active { editor.beginSlider() } else { editor.endSlider() }
            }.accessibilityLabel(label)
            PixelField(title: label, value: Binding(get: { Int(value.wrappedValue.rounded()) },
                set: { value.wrappedValue = CGFloat($0) }), minimum: range.lowerBound, limit: limit ?? range.upperBound)
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 15)
        }
    }

    @ViewBuilder private func placement(_ layer: TextLayer) -> some View {
        HStack {
            Text("位置").fontWeight(.medium)
            Spacer()
            Button("水平居中") { editor.updateText { $0.position.x = editor.viewport.image.width / 2 } }
            Button("垂直居中") { editor.updateText { $0.position.y = editor.viewport.image.height / 2 } }
        }.controlSize(.small)
        HStack(spacing: 6) {
            Text("X")
            coordinate("横坐标", binding(layer, \.position.x), editor.viewport.image.width)
            Spacer()
            Text("Y")
            coordinate("纵坐标", binding(layer, \.position.y), editor.viewport.image.height)
            Text("px").foregroundStyle(.secondary)
        }
        Text("拖动时自动吸附中线，按住 ⌥ 暂停吸附。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func coordinate(_ title: String, _ value: Binding<CGFloat>, _ limit: CGFloat) -> some View {
        PixelField(title: title, value: Binding(get: { Int(value.wrappedValue.rounded()) },
            set: { value.wrappedValue = CGFloat($0) }), limit: Int(limit))
    }
}

/// 使用系统纯文本输入，保留输入法的组合文本、选择和原生粘贴行为。
struct LayerInput: NSViewRepresentable {
    let editor: Editor
    let layer: TextLayer

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, id: layer.id) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        let field = scroll.documentView as! NSTextView
        field.isRichText = false
        field.importsGraphics = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 14)
        field.textContainerInset = NSSize(width: 4, height: 7)
        field.setAccessibilityLabel("文字内容")
        field.string = layer.content
        field.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let field = scroll.documentView as? NSTextView else { return }
        if !field.hasMarkedText(), field.string != layer.content { field.string = layer.content }
        if editor.focusRequest == layer.id {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, editor.focusRequest == layer.id else { return }
                editor.focusRequest = nil
                window.makeFirstResponder(field)
                field.selectAll(nil)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let editor: Editor
        let id: UUID
        init(editor: Editor, id: UUID) { self.editor = editor; self.id = id }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            editor.typeText(view.string, in: id)
        }
        func textDidEndEditing(_ notification: Notification) {
            if editor.selectedID == id { editor.endTyping() }
        }
    }
}
