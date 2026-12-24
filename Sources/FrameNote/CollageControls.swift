import SwiftUI
import FrameCore

struct CollageControls: View {
    @ObservedObject var editor: Editor
    private var studio: Studio { editor.style.studio }
    private var count: Int { studio.grid.count }

    var body: some View {
        HStack {
            Button { editor.pickPhotos() } label: {
                Label("添加照片…", systemImage: "photo.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!editor.canExport || editor.availableCells.isEmpty)
            Spacer()
            Picker("格数", selection: Binding(get: { studio.grid }, set: editor.chooseGrid)) {
                ForEach(GridMode.allCases, id: \.self) { mode in
                    Text(mode.count > 2 ? "\(mode.count) 张" : mode.rawValue).tag(mode)
                }
            }.labelsHidden().fixedSize()
        }
        if count == 1 {
            Text("选择一张或多张照片，与当前照片拼成一张。最多 9 张。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            if count == 2 {
                Picker("排列", selection: Binding(get: { studio.grid }, set: editor.chooseGrid)) {
                    Text("左右").tag(GridMode.horizontal)
                    Text("上下").tag(GridMode.vertical)
                }.labelsHidden().pickerStyle(.segmented)
            } else {
                Picker("排列", selection: Binding(get: { studio.arrangement ?? .grid }, set: { layout in
                    editor.studio { $0.partition = nil; $0.arrangement = layout == .grid ? nil : layout }
                })) {
                    ForEach(CollageLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            CollagePatterns(editor: editor)
            PhotoStrip(editor: editor)
            HStack {
                let primary = editor.cell == studio.primaryIndex
                Text(primary ? "主照片" : studio.extra(at: editor.cell)?.name ?? "沿用主照片")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button { editor.shiftCell(-1) } label: { Image(systemName: "arrow.left") }
                    .disabled(editor.cell == 0).help("前移一格")
                Button { editor.shiftCell(1) } label: { Image(systemName: "arrow.right") }
                    .disabled(editor.cell == count - 1).help("后移一格")
                Button("替换此格") { editor.pickPhotos(replacing: true) }.disabled(!editor.canExport)
                Button { editor.removeCell() } label: { Image(systemName: "trash") }
                    .disabled(primary).help(primary ? "主照片可替换" : "移除此格")
            }
        }
    }

}

struct PhotoStrip: View {
    @ObservedObject var editor: Editor
    private var studio: Studio { editor.style.studio }
    private var count: Int { studio.grid.count }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(count, 5)), spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                thumbnail(index)
                    .draggable("\(editor.sessionID):\(index)")
                    .dropDestination(for: String.self) { items, _ in
                        guard items.count == 1, let token = items.first,
                              let source = (0..<count).first(where: { token == "\(editor.sessionID):\($0)" }),
                              source != index else { return false }
                        editor.swapPhotos(source, index)
                        return true
                    }
            }
        }
    }

    private func thumbnail(_ index: Int) -> some View {
        let selected = editor.cell == index
        let extra = studio.extra(at: index)
        let primary = index == studio.primaryIndex
        return Button {
            editor.select(nil)
            editor.activeCell = index
            editor.dragPhoto = true
        } label: {
            Color.secondary.opacity(0.1).frame(height: 46)
                .overlay {
                    if let image = extra?.image ?? editor.photo?.preview {
                        // 等比填充会超出缩略图，不能让溢出的图片拦截排列按钮。
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .allowsHitTesting(false)
                            .opacity(primary || extra != nil ? 1 : 0.45)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 5).background(.black.opacity(0.65), in: Capsule()).padding(3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3) }
        }.buttonStyle(.plain).help(primary ? "主照片" : extra?.name ?? "沿用主照片，可替换")
    }
}

private struct CollagePatterns: View {
    @ObservedObject var editor: Editor
    private var studio: Studio { editor.style.studio }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("拼图模板").fontWeight(.medium)
                Spacer()
                Button(studio.mode == .originalCollage ? "恢复自动" : "恢复均分") { editor.choosePreset(nil) }
                    .disabled(studio.partition == nil)
            }
            HStack(spacing: 5) {
                ForEach(CollagePreset.choices(for: studio.grid), id: \.self) { preset in
                    if let plan = preset.plan(for: studio.grid) {
                        let selected = plan == studio.partition
                        Button { editor.choosePreset(preset) } label: {
                            VStack(spacing: 4) {
                                Canvas { graphics, size in
                                    let box = CGRect(origin: .zero, size: size)
                                    for cell in plan.geometry(in: box, gap: 2).cells {
                                        graphics.fill(Path(roundedRect: cell, cornerRadius: 1.5),
                                            with: .color(selected ? .accentColor : .secondary.opacity(0.65)))
                                    }
                                }.frame(height: 25)
                                Text(preset.rawValue).font(.caption).lineLimit(1)
                            }
                            .frame(maxWidth: studio.grid.count == 2 ? 64 : .infinity)
                            .padding(4)
                            .background(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("拖分割线调比例，拖到另一格换位。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
