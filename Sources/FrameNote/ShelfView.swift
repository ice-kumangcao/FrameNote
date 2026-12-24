import SwiftUI
import FrameCore

struct ShelfView: View {
    @ObservedObject var editor: Editor
    @ObservedObject var library: StudioLibrary

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible())]
    static let presets: [(name: String, symbol: String, color: Color)] = [
        ("拍立得", "photo.artframe", .blue),
        ("复古邮票", "rectangle.dashed", .brown),
        ("薄荷波浪", "water.waves", .teal),
        ("胶片日记", "film", .indigo),
        ("手账胶带", "book.closed", .orange),
        ("粉色花边", "camera.macro", .pink)
    ]

    var body: some View {
        let items = library.displayed
        VStack(spacing:12) {
            HStack {
                Text("素材库").font(.headline)
                Spacer()
                if library.importing { ProgressView().controlSize(.small) }
                Button { library.importPanel() } label: { Image(systemName:"plus") }
                    .help("导入文件或文件夹")
            }
            Picker("分类",selection:$library.shelf) {
                ForEach(Shelf.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                .onChange(of:library.shelf) { _,_ in library.category = "全部"; library.query = "" }
            TextField("搜索" + library.shelf.rawValue,text:$library.query)
                .textFieldStyle(.roundedBorder)
            HStack {
                Menu {
                    ForEach(["全部","收藏","最近"],id:\.self) { name in
                        Button(name) { library.category = name }
                    }
                    Divider()
                    let groups = Set(library.items.filter { $0.kind == library.shelf }.map { library.meta.groups[$0.id] ?? $0.category })
                    ForEach(groups.sorted(),id:\.self) { name in Button(name) { library.category = name } }
                } label: {
                    Label(library.category,systemImage:"line.3.horizontal.decrease")
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Text("\(items.count) 项").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if library.showsPresets {
                        quickStyles
                        Divider().padding(.vertical, 11)
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { item in card(item) }
                    }.padding(3)
                    if items.isEmpty {
                        Text("暂无匹配素材").foregroundStyle(.secondary).padding(.top,36)
                    }
                }
            }
            Divider()
            Button { library.importPanel() } label: {
                Label("导入" + library.shelf.rawValue,systemImage:"folder.badge.plus").frame(maxWidth:.infinity)
            }
            if library.shelf == .template {
                Toggle("打开照片时套用最近模板",isOn:Binding(get:{library.meta.reuse == true},set:{
                    library.meta.reuse = $0
                    library.save()
                })).controlSize(.small)
            }
            Button { editor.saveTemplate() } label: {
                Label("保存当前模板",systemImage:"square.and.arrow.down").frame(maxWidth:.infinity)
            }
        }
        .padding(12)
        .background(.bar)
        .onAppear { if library.items.isEmpty { library.refresh() } }
    }

    private var quickStyles: some View {
        DisclosureGroup(isExpanded: $library.presetsExpanded) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Self.presets, id: \.name) { preset in
                    Button { editor.preset(preset.name) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: preset.symbol)
                                .foregroundStyle(preset.color).frame(width: 15)
                            Text(preset.name).lineLimit(1)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.leading, 9)
                        .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
                        .background(preset.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .previewFrame(.preset(preset.name), in: editor)
                }
            }.padding(.top, 6)
        } label: {
            Text("快捷样式").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
    }

    private func card(_ item: LibraryItem) -> some View {
        let frame = item.builtinFrame
        let overlay = editor.style.studio.overlay
        let selected = frame != nil && overlay?.hasEdgeGuides == true && overlay?.name == frame?.rawValue
        return VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Button {
                    library.used(item)
                    editor.useArtwork(item.url, as: item.kind)
                } label: {
                    if item.kind == .frame, let art = item.thumbnail {
                        framePreview(art, builtin: frame != nil, selected: selected)
                    } else {
                        ZStack {
                            Color.primary.opacity(0.05)
                            if let art = item.thumbnail {
                                Image(decorative: art, scale: 1).resizable().scaledToFit().padding(4)
                            } else { Image(systemName: "photo.stack").font(.title) }
                        }
                        .frame(height: item.kind == .sticker ? 86 : 110).clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }.buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .previewFrame(item.kind == .frame ? .artwork(item.url) : nil, in: editor)
                .onDrag {
                    editor.cancelFramePreview()
                    return NSItemProvider(item: Data(item.id.utf8) as NSData, typeIdentifier:"local.framenote.asset")
                }
                if item.kind != .frame {
                    favorite(item).foregroundStyle(.white).background(.black.opacity(0.55), in: Circle()).padding(3)
                }
            }
            if item.kind == .frame {
                HStack(spacing: 2) {
                    Text(item.caption).font(.system(size: 11, weight: .medium)).lineLimit(2)
                        .foregroundStyle(selected ? Color.accentColor : .primary)
                    Spacer(minLength: 0)
                    favorite(item)
                        .foregroundStyle(library.meta.favorites.contains(item.id) ? Color.pink : .secondary)
                }.padding(.leading, 3)
            } else {
                Text(item.caption).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            }
        }.help(item.name)
        .contextMenu {
            Button("设置分类…") { library.assign(item) }
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }

    private func framePreview(_ art: CGImage, builtin: Bool, selected: Bool) -> some View {
        Image(decorative: art, scale: 1)
            .resizable().scaledToFit()
            .background {
                // 内置相框的透明区域就是照片窗口，导入素材可能还有透明外缘。
                if builtin, let photo = editor.photo {
                    Image(decorative: photo.preview, scale: 1).resizable().scaledToFill().clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 120)
            .padding(3)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
    }

    private func favorite(_ item: LibraryItem) -> some View {
        let saved = library.meta.favorites.contains(item.id)
        return Button {
            if saved { library.meta.favorites.remove(item.id) }
            else { library.meta.favorites.insert(item.id) }
            library.save()
        } label: {
            Image(systemName: saved ? "heart.fill" : "heart")
                .font(.system(size: 11)).frame(width: 21, height: 21).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(saved ? "取消收藏" : "收藏")
        .accessibilityLabel((saved ? "取消收藏" : "收藏") + item.name)
    }

}

extension Editor {
    func preset(_ name:String) {
        guard let photo, let preset = FramePreset(rawValue: name) else { return }
        cancelFramePreview()
        select(nil)
        changeLayout { $0 = preset.applied(to: $0, pixels: photo.pixels) }
        dragPhoto = style.studio.grid != .one
        showInspector = true
        inspector = .studio
        viewport.setZoom(nil)
    }
}
