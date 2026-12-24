import SwiftUI
import FrameCore

struct BorderInspector: View {
    @ObservedObject var editor: Editor

    private var shortSide: Int {
        guard let size = editor.photo?.pixels else { return 0 }
        return Int(min(size.width, size.height))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("画布与边框").font(.headline)
                Spacer()
                Button(action: editor.undo) { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!editor.canUndo).help("撤销  ⌘Z").accessibilityLabel("撤销")
                Button(action: editor.redo) { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!editor.canRedo).help("重做  ⇧⌘Z").accessibilityLabel("重做")
                Button("重置", action: editor.resetStyle).disabled(editor.style == CanvasStyle())
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 18).frame(height: 50)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    palette("背景颜色", key: \.background)
                    Divider()
                    VStack(spacing: 12) {
                        HStack {
                            Text("画布留白").fontWeight(.medium)
                            Spacer()
                            Toggle("四边联动", isOn: Binding(get: { editor.linked }, set: editor.setLinked))
                                .toggleStyle(.switch).controlSize(.small).fixedSize()
                                .help("开启时，四边统一为上方留白值")
                        }
                        if editor.linked {
                            margin("四边", \.top)
                        } else {
                            margin("上", \.top)
                            margin("下", \.bottom)
                            margin("左", \.left)
                            margin("右", \.right)
                        }
                    }
                    Divider()
                    VStack(spacing: 12) {
                        palette("外描边", key: \.borderColor)
                        pixels("宽度", value: binding(\.borderWidth), range: max(32, min(200, shortSide / 10)))
                    }
                    Divider()
                    pixels("圆角", value: binding(\.radius), range: max(1, shortSide / 2),
                           limit: shortSide / 2)
                        .disabled(shortSide < 2)
                }.padding(18)
            }
            Divider()
            PhotoSizeButtons(editor: editor)
                .padding(.horizontal, 18).padding(.top, 12)
            HStack {
                Menu(editor.style.studio.modeTitle) { CanvasModeButtons(editor: editor) }.fixedSize()
                Spacer()
                let size = editor.viewport.image
                Text("\(Int(size.width)) × \(Int(size.height)) px").monospacedDigit()
            }.font(.callout).padding(.horizontal, 18).frame(height: 42)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func binding<T>(_ key: WritableKeyPath<CanvasStyle, T>) -> Binding<T> {
        Binding(get: { editor.style[keyPath: key] },
                set: { new in editor.change { $0[keyPath: key] = new } })
    }

    private func margin(_ title: String, _ key: WritableKeyPath<Margins, Int>) -> some View {
        let value = Binding<Int>(get: { editor.style.margins[keyPath: key] }, set: { number in
            editor.change { style in
                if editor.linked { style.margins = Margins(all: number) }
                else { style.margins[keyPath: key] = number }
            }
        })
        return pixels(title, value: value, range: max(100, min(2000, shortSide / 2)))
    }

    private func pixels(_ title: String, value: Binding<Int>, range: Int, limit: Int = 32768) -> some View {
        HStack(spacing: 6) {
            Text(title).frame(width: 30, alignment: .leading)
            Slider(value: Binding(get: { Double(min(value.wrappedValue, range)) },
                                  set: { value.wrappedValue = Int($0.rounded()) }),
                   in: 0...Double(range)) { editing in
                if editing { editor.beginSlider() } else { editor.endSlider() }
            }
            .accessibilityLabel(title)
            PixelField(title: title, value: value, limit: limit)
            Text("px").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func palette(_ title: String, key: WritableKeyPath<CanvasStyle, RGBA>) -> some View {
        let value = binding(key)
        let colors: [(String, RGBA)] = [
            ("透明", .clear), ("白色", .white), ("象牙白", RGBA(0.97, 0.94, 0.87)),
            ("浅绿", RGBA(0.73, 0.83, 0.77)), ("雾蓝", RGBA(0.65, 0.76, 0.91)),
            ("深灰", RGBA(0.19, 0.21, 0.25)), ("黑色", .black)
        ]
        return VStack(spacing: 10) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                ColorPicker("自定义" + title, selection: Binding(get: { value.wrappedValue.color }, set: {
                    guard let rgb = NSColor($0).usingColorSpace(.sRGB) else { return }
                    value.wrappedValue = RGBA(rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent)
                }), supportsOpacity: true).labelsHidden().help("自定义颜色和透明度")
            }
            HStack(spacing: 0) {
                ForEach(colors.indices, id: \.self) { i in
                    let (name, swatch) = colors[i]
                    if i > 0 { Spacer(minLength: 3) }
                    Button { value.wrappedValue = swatch } label: {
                        Circle().fill(swatch.color)
                            .background { if swatch.alpha == 0 { TransparencyGrid().clipShape(Circle()) } }
                            .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                            .frame(width: 23, height: 23)
                            .overlay {
                                if value.wrappedValue == swatch {
                                    Circle().stroke(Color.accentColor, lineWidth: 2).padding(-3)
                                }
                            }
                            .contentShape(Circle())
                    }.buttonStyle(.plain).help(name).accessibilityLabel(title + "，" + name)
                }
            }.padding(3)
        }
    }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

struct PixelField: View {
    let title: String
    @Binding var value: Int
    var minimum: Int = 0
    let limit: Int
    private final class Input: ObservableObject {
        @Published var draft: String?
    }
    @StateObject private var input = Input()
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: Binding(get: { input.draft ?? String(value) }, set: { input.draft = $0 }))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
            .monospacedDigit().frame(width: 57).focused($focused)
            .accessibilityLabel(title + "像素")
            .onSubmit { commit(); focused = false }
            .onChange(of: focused) { _, active in if !active { commit() } }
            .onChange(of: value) { _, _ in input.draft = nil }
            .onExitCommand { input.draft = nil; focused = false }
    }

    private func commit() {
        if let draft = input.draft, let n = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)) {
            value = min(limit, max(minimum, n))
        }
        input.draft = nil
    }
}
