import SwiftUI
import FrameCore

struct CanvasModeButtons: View {
    @ObservedObject var editor: Editor

    var body: some View {
        let frame = editor.style.studio.overlay != nil
        if editor.style.studio.grid == .one {
            Button("原图分辨率") { editor.setCanvasMode(.original) }
        } else {
            Button("原图拼接") { editor.setCanvasMode(.originalCollage) }
            Button("普通拼接（主图尺寸）") { editor.setCanvasMode(.original) }
        }
        Button("原图外扩") { editor.setCanvasMode(.expanded) }
            .disabled(frame)
            .help("普通边框向照片四周扩展。使用艺术相框时可选高清相框。")
        if frame {
            Button("高清相框") { editor.setCanvasMode(.highResolution) }
            Button("相框原始尺寸") { editor.setCanvasMode(.artwork) }
        }
        Button("固定当前尺寸") { editor.setCanvasMode(.fixed) }
    }
}

struct StudioInspector: View {
    @ObservedObject var editor: Editor
    private var studio: Studio { editor.style.studio }
    private var crop: Placement { studio.placements[editor.cell] }
    private var size: CGSize { editor.viewport.image }

    private func link<T>(_ key:WritableKeyPath<Studio,T>) -> Binding<T> {
        Binding(get:{ editor.style.studio[keyPath:key] },set:{ v in editor.studio { $0[keyPath:key] = v } })
    }
    private func placement<T>(_ key:WritableKeyPath<Placement,T>) -> Binding<T> {
        let i = editor.cell
        return Binding(get:{ editor.style.studio.placements[i][keyPath:key] },
                       set:{ v in editor.studio { $0.placements[i][keyPath:key] = v } })
    }
    private func sticker<T>(_ item:Sticker,_ key:WritableKeyPath<Sticker,T>) -> Binding<T> {
        Binding(get:{ editor.sticker?[keyPath:key] ?? item[keyPath:key] },
                set:{ v in editor.updateSticker { $0[keyPath:key] = v } })
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(editor.inspector == .sticker ? "贴纸图层" : editor.inspector == .collage ? "拼图" : "相框与构图").font(.headline)
                Spacer()
                Button(action:editor.undo) { Image(systemName:"arrow.uturn.backward") }.disabled(!editor.canUndo)
                Button(action:editor.redo) { Image(systemName:"arrow.uturn.forward") }.disabled(!editor.canRedo)
            }.buttonStyle(.borderless).padding(.horizontal,14).frame(height:38)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if editor.inspector == .sticker { stickerTools }
                    else if editor.inspector == .collage {
                        if studio.grid != .one { collageOutput }
                        CollageControls(editor: editor)
                        if studio.grid != .one {
                            slider("间距",link(\.gap),0...160,1,"px")
                        }
                        Divider()
                        photo
                        Divider()
                        dimensions
                    }
                    else {
                        frame
                        Divider()
                        dimensions
                        Divider()
                        photo
                        Divider()
                        decoration
                    }
                }.padding(14).controlSize(.small)
            }
        }.background(Color(nsColor:.windowBackgroundColor))
    }

    @ViewBuilder private var frame: some View {
        if let art = studio.overlay {
            HStack {
                Text(BuiltinFrame(rawValue:art.name)?.title ?? art.name).lineLimit(1)
                Spacer()
                Button("移除", action:editor.removeFrame)
            }
            slider("不透明度",link(\.alpha),0...1,100,"%")
            if art.hasEdgeGuides && !studio.nineSlice {
                Toggle("延展边缘铺满画布",isOn:Binding(get:{studio.extendsEdges},set:{ enabled in
                    editor.change { $0.studio.extendEdges = enabled; $0.fitOpening(art,canvas:size) }
                })).help("保留小熊和文字比例，关闭后相框等比居中")
            } else {
                Toggle("九宫格拉伸",isOn:Binding(get:{studio.nineSlice},set:{ enabled in
                    editor.change { $0.studio.nineSlice = enabled; $0.fitOpening(art,canvas:size) }
                })).help("保留四角比例，拉伸边缘和中心以填满画布")
            }
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                ForEach(BuiltinFrame.available,id:\.self) { frame in
                    Button { editor.useArtwork(frame.url,as:.frame) } label: {
                        Label(frame.shortTitle,systemImage:frame.symbol).frame(maxWidth:.infinity)
                    }.buttonStyle(.bordered).help(frame.title)
                    .previewFrame(.artwork(frame.url), in: editor)
                }
            }
        }
        HStack {
            Button("导入相框…") { editor.pickImage(.frame) }
            Button("换照片保留布局") { editor.open(.keepLayout) }
        }
    }

    @ViewBuilder private var pixelFields: some View {
        PixelField(title:"宽度",value:Binding(get:{Int(size.width)},set:{ editor.resizeCanvas(CGSize(width:CGFloat($0),height:size.height)) }),minimum:1,limit:65535)
        Text("×")
        PixelField(title:"高度",value:Binding(get:{Int(size.height)},set:{ editor.resizeCanvas(CGSize(width:size.width,height:CGFloat($0))) }),minimum:1,limit:65535)
        Text("px")
    }

    @ViewBuilder private var collageOutput: some View {
        HStack {
            Menu(studio.modeTitle) {
                Button("原图拼接") { editor.setCanvasMode(.originalCollage) }
                Button("普通拼接（主图尺寸）") { editor.setCanvasMode(.original) }
                Button("自定义尺寸") { editor.setCanvasMode(.fixed) }
            }.fixedSize()
            Spacer()
            pixelFields
        }
        if let doc = editor.document, let error = outputError(doc) {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func outputError(_ doc: EditDocument) -> String? {
        do {
            try ImageExport(doc).validate()
            return nil
        } catch { return error.localizedDescription }
    }

    @ViewBuilder private var dimensions: some View {
        HStack {
            Text("画布").fontWeight(.medium)
            Spacer()
            Menu(studio.modeTitle) {
                CanvasModeButtons(editor: editor)
                Divider()
                ForEach(Paper.presets,id:\.name) { paper in
                    Button(paper.title(for: size)) { editor.applyPaper(paper) }
                }
            }.fixedSize()
        }
        PhotoSizeButtons(editor: editor)
        HStack {
            if editor.inspector != .collage || studio.grid == .one {
                pixelFields
            } else {
                Text("分辨率")
            }
            Spacer()
            Menu("\(studio.ppi) PPI") {
                ForEach([150,200,300,600],id:\.self) { ppi in
                    Button("\(ppi) PPI") {
                        let factor = CGFloat(ppi)/CGFloat(studio.ppi)
                        if studio.canvas != nil {
                            let target = CGSize(width:min(65535,max(1,(size.width*factor).rounded())),
                                                height:min(65535,max(1,(size.height*factor).rounded())))
                            editor.resizeCanvas(target,ppi:ppi)
                        } else { editor.studio { $0.ppi = ppi } }
                    }
                }
                Divider()
                Button("自定义尺寸…",action:editor.customSize)
            }.fixedSize()
        }
        Text(String(format:"%.1f × %.1f mm",size.width*25.4/CGFloat(studio.ppi),size.height*25.4/CGFloat(studio.ppi)))
            .font(.caption).foregroundStyle(.secondary)
        if let art = studio.overlay, studio.mode == .original, !studio.fillsCanvas,
           abs(art.size.width * size.height - size.width * art.size.height) > size.height {
            Text("相框等比居中，四周可能留空。选择「高清相框」可按相框比例输出。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        if let warning = editor.document?.resolutionWarning {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
            Button(studio.grid == .one ? "恢复原图分辨率" : "切换到原图拼接") {
                editor.setCanvasMode(studio.grid == .one ? .original : .originalCollage)
            }
        }
        if let quality = editor.effectivePPI {
            Label("最低有效分辨率约 \(quality) PPI",systemImage:quality < 180 ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.caption).foregroundStyle(quality < 180 ? Color.orange : Color.secondary)
        }
    }

    @ViewBuilder private var photo: some View {
        HStack {
            Text(studio.grid == .one ? "照片窗口" : "第 \(editor.cell + 1) 格").fontWeight(.medium)
            Spacer()
            if editor.inspector == .collage && studio.grid != .one {
                Button("全部完整") {
                    editor.finishAction()
                    editor.studio { current in
                        for i in 0..<current.grid.count {
                            current.placements[i].fit = .contain
                            current.placements[i].zoom = 1
                            current.placements[i].offset = .zero
                        }
                    }
                }.help("让所有照片在各自的格子内居中完整显示")
            } else if editor.inspector != .collage {
                Button("拼图…") { editor.select(nil); editor.inspector = .collage }
            }
            Button("重置构图") { editor.studio { $0.placements[editor.cell].resetCrop() } }
        }
        Toggle("拖动画布内照片",isOn:$editor.dragPhoto)
            .toggleStyle(.switch).help("开启后拖动照片改变构图，关闭后可平移预览")
        Picker("适配",selection:placement(\.fit)) {
            ForEach(Fit.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
        slider("缩放",placement(\.zoom),crop.fit == .cover ? 1...5 : 0.1...5,100,"%")
        slider("角度",placement(\.angle),-180...180,1,"°")
        HStack {
            Button("旋转 90°") {
                editor.studio { s in
                    let next = crop.angle + 90
                    s.placements[editor.cell].angle = next > 180 ? next-360 : next
                }
            }
            Toggle("水平翻转",isOn:placement(\.flipX)).toggleStyle(.button)
            Toggle("垂直翻转",isOn:placement(\.flipY)).toggleStyle(.button)
        }
        Picker("形状",selection:link(\.shape)) {
            ForEach(Shape.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        Toggle("照片阴影",isOn:link(\.shadow))
        Text("在「边框」中调整四边留白，可改变照片窗口范围。").font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var decoration: some View {
        Text("装饰与背景").fontWeight(.medium)
        Picker("描边样式",selection:link(\.trim)) {
            ForEach(Trim.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        if editor.style.borderWidth == 0 && [.double,.lace,.dashed].contains(studio.trim) {
            Button("启用 8 px 描边") { editor.change { $0.borderWidth = 8 } }
        }
        Picker("背景样式",selection:link(\.surface)) {
            ForEach(Surface.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        ColorPicker("装饰色",selection:Binding(get:{studio.accent.color},set:{ value in
            if let c = NSColor(value).usingColorSpace(.sRGB) {
                editor.studio { $0.accent = RGBA(c.redComponent,c.greenComponent,c.blueComponent) }
            }
        }),supportsOpacity:false)
        HStack {
            Button("选择背景图片…") { editor.pickImage(.background) }
            Button("透明画布背景") {
                editor.change { $0.background = .clear; $0.studio.surface = .plain }
            }.help("清除画布底色和背景效果，保留照片与相框。用 PNG 导出透明区域。")
        }
        Button("恢复普通照片") { editor.changeLayout { $0 = CanvasStyle() } }
            .help("移除画布装饰和贴纸，保留文字。可撤销。")
    }

    @ViewBuilder private var stickerTools: some View {
        HStack {
            Button {
                editor.library.shelf = .sticker
                editor.library.category = "全部"
                editor.library.query = ""
                editor.showShelf = true
            } label: {
                Label("贴纸库",systemImage:"square.grid.2x2").frame(maxWidth:.infinity)
            }.buttonStyle(.borderedProminent)
            Button { editor.pickImage(.sticker) } label: {
                Label("从文件添加…",systemImage:"plus").frame(maxWidth:.infinity)
            }
        }
        ForEach(Array(studio.stickers.reversed())) { item in
            Button { editor.pickSticker(item.id) } label: {
                HStack {
                    Image(decorative:item.art.image,scale:1).resizable().scaledToFit().frame(width:32,height:32)
                    Text(item.art.name).lineLimit(1)
                    Spacer()
                    if item.locked { Image(systemName:"lock.fill") }
                }.padding(5).background(item.id == editor.stickerID ? Color.accentColor.opacity(0.18) : .clear,in:RoundedRectangle(cornerRadius:6))
            }.buttonStyle(.plain)
        }
        if let item = editor.sticker {
            Divider()
            HStack {
                Button("上移") { editor.shiftSticker(1) }
                Button("下移") { editor.shiftSticker(-1) }
                Button("复制",action:editor.copySticker)
                Button("删除") { editor.shiftSticker(0) }
            }
            Toggle("锁定",isOn:sticker(item,\.locked))
            Group {
                slider("宽度",sticker(item,\.width),0.02...1.5,100,"%")
                slider("旋转",sticker(item,\.rotation),-180...180,1,"°")
                slider("不透明度",sticker(item,\.opacity),0...1,100,"%")
                HStack {
                    Toggle("水平翻转",isOn:sticker(item,\.flipX)).toggleStyle(.button)
                    Toggle("垂直翻转",isOn:sticker(item,\.flipY)).toggleStyle(.button)
                }
                Toggle("白色描边",isOn:sticker(item,\.outline))
                Toggle("投影",isOn:sticker(item,\.shadow))
                Toggle("覆盖在文字上方",isOn:sticker(item,\.aboveText))
                Button("自动抠出主体",action:editor.removeBackground)
                Text("拖动贴纸吸附边缘和中线，按 ⌥ 暂停吸附。").font(.caption).foregroundStyle(.secondary)
            }.disabled(item.locked)
        } else {
            Text("在贴纸库里点选素材，或把贴纸拖到照片上。也可以从文件添加图片。").foregroundStyle(.secondary)
        }
    }

    private func slider(_ name:String,_ value:Binding<CGFloat>,_ range:ClosedRange<CGFloat>,_ factor:CGFloat,_ unit:String) -> some View {
        HStack {
            Text(name)
            Slider(value:value,in:range) { active in
                if active { editor.beginSlider() } else { editor.endSlider() }
            }
            Text("\(Int((value.wrappedValue*factor).rounded()))" + unit).monospacedDigit().frame(width:54,alignment:.trailing)
        }
    }
}

struct PhotoSizeButtons: View {
    @ObservedObject var editor: Editor

    var body: some View {
        let size = editor.viewport.image
        let studio = editor.style.studio
        HStack {
            ForEach(Paper.quickSizes, id: \.name) { paper in
                let target = paper.size(studio.ppi, for: size)
                let selected = studio.canvas == target
                Button { editor.applyPaper(paper) } label: {
                    HStack(spacing: 4) {
                        if selected { Image(systemName: "checkmark") }
                        Text(paper.title(for: size))
                    }.frame(maxWidth: .infinity)
                }
                .tint(selected ? Color.accentColor : nil)
                .help("\(Int(target.width)) × \(Int(target.height)) px · \(studio.ppi) PPI")
            }
            Button { editor.resizeCanvas(CGSize(width: size.height, height: size.width)) } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }.help("交换宽高").accessibilityLabel("交换宽高")
        }.buttonStyle(.bordered).controlSize(.small)
    }
}

struct Paper {
    let label:String
    let mm:CGSize
    let aspect: (Int, Int)?
    init(_ name:String,_ w:CGFloat,_ h:CGFloat, aspect: (Int, Int)? = nil) {
        label = name
        mm = CGSize(width:w,height:h)
        self.aspect = aspect
    }
    var name: String { title(for: .zero) }
    func title(for canvas: CGSize) -> String {
        guard let (w,h) = aspect else { return label }
        return canvas.width > canvas.height ? "\(label) · \(h):\(w)" : "\(label) · \(w):\(h)"
    }
    func size(_ ppi:Int, for canvas: CGSize = .zero) -> CGSize {
        let w = (mm.width*CGFloat(ppi)/25.4).rounded()
        let h = (mm.height*CGFloat(ppi)/25.4).rounded()
        let landscape = aspect != nil && canvas.width > canvas.height
        return landscape ? CGSize(width:h,height:w) : CGSize(width:w,height:h)
    }
    static let four = Paper("4 寸",76.2,101.6,aspect:(3,4))
    static let six = Paper("6 寸",101.6,152.4,aspect:(2,3))
    static let quickSizes = [four,six]
    static let presets = quickSizes + [Paper("3 寸",50.8,76.2),Paper("5 寸",88.9,127),
                          Paper("大 6 寸 · 3:4",114.3,152.4),Paper("7 寸",127,177.8),Paper("8 寸",152.4,203.2),
                          Paper("方形 · 10 cm",100,100),Paper("A6",105,148),Paper("A5",148,210),Paper("A4",210,297)]
}

extension Editor {
    func applyPaper(_ paper: Paper) {
        resizeCanvas(paper.size(style.studio.ppi, for: viewport.image))
    }

    var effectivePPI: Int? {
        guard let doc = document else { return nil }
        let s = style.studio, size = doc.layout.size
        var scale:CGFloat = 0
        for (i,r) in s.cells(doc.layout.image, primary: doc.photo.pixels).enumerated() {
            let source = s.placements[i].croppedSize(s.extra(at: i)?.size ?? doc.photo.pixels)
            scale = max(scale,s.placements[i].scale(source:source,in:r))
        }
        if let frame = s.overlay {
            let x = size.width/frame.size.width, y = size.height/frame.size.height
            scale = max(scale,s.nineSlice ? max(x,y) : min(x,y))
        }
        for item in s.stickers { scale = max(scale,item.width*size.width/item.art.size.width) }
        return Int(CGFloat(s.ppi)/max(0.00001,scale))
    }
}

extension Editor {
    func customSize() {
        let alert = NSAlert()
        alert.messageText = "自定义画布"
        alert.informativeText = "按毫米和 PPI 计算输出像素。"
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.frame.size = NSSize(width:260,height:100)
        func input(_ title:String, _ value:CGFloat) -> NSTextField {
            let field = NSTextField(string:String(format:"%.2f",value))
            field.widthAnchor.constraint(equalToConstant:124).isActive = true
            stack.addArrangedSubview(NSStackView(views:[NSTextField(labelWithString:title),field]))
            return field
        }
        let w = input("宽度 mm",viewport.image.width*25.4/CGFloat(style.studio.ppi))
        let h = input("高度 mm",viewport.image.height*25.4/CGFloat(style.studio.ppi))
        let res = input("分辨率 PPI",CGFloat(style.studio.ppi))
        alert.accessoryView = stack
        alert.addButton(withTitle:"应用")
        alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let ppi = res.integerValue
        let size = Paper("",w.doubleValue,h.doubleValue).size(ppi)
        guard (1...2400).contains(ppi), (1...65535).contains(size.width), (1...65535).contains(size.height) else {
            library.problem = "请输入有效尺寸（1–65535 像素）与分辨率（1–2400 PPI）。"
            return
        }
        resizeCanvas(size,ppi:ppi)
    }
}
