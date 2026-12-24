import SwiftUI
import FrameCore
import CoreLocation

extension Editor {
    func loadNearbyIfNeeded(using search: @escaping @MainActor (PhotoCoordinates) async throws -> [NearbySite] = PlaceResult.nearbySites) {
        guard automaticLookup, !lookingUp, nearbyTask == nil, nearbySites.isEmpty,
              inspector == .watermark, let document,
              let coordinate = queryCoordinate else { return }
        let mark = style.studio.watermark
        let mode = mark?.place ?? Watermark().place
        guard mode.usesSite,
              mark?.enabled == true || document.resolvedCaption.selectedSite(for:document.photo.capture,mode:mode) == nil else { return }
        let token = lookupID, session = sessionID
        loadingNearby = true
        nearbyTask = Task { [weak self] in
            let sites = try? await search(coordinate)
            guard let self, session == sessionID, token == lookupID, !Task.isCancelled else { return }
            nearbySites = sites ?? []
            loadingNearby = false
            nearbyTask = nil
        }
    }

    func lookupPlace(using resolve: @escaping @MainActor (PhotoCoordinates) async throws -> PlaceResult = PlaceResult.resolve) {
        guard !lookingUp, let coordinate = queryCoordinate else { return }
        let id = sessionID, token = lookupID
        lookingUp = true
        manualLookupInProgress = true
        lookupMessage = nil
        lookupTask = Task { [weak self] in
            defer {
                if self?.sessionID == id && self?.lookupID == token {
                    self?.manualLookupInProgress = false
                    self?.lookingUp = false
                    self?.lookupTask = nil
                }
            }
            do {
                let place = try await resolve(coordinate)
                guard let self, self.sessionID == id, self.lookupID == token, !Task.isCancelled else { return }
                guard place.photoPlace != nil || !place.nearby.isEmpty else { throw CLError(.geocodeFoundNoResult) }
                self.nearbySites = place.nearby
                self.editCaption {
                    if let result = place.photoPlace {
                        $0.useLookup(result,at:coordinate)
                    }
                }
            } catch {
                if self?.sessionID == id && self?.lookupID == token && !Task.isCancelled {
                    self?.lookupMessage = "没有查到地点，请检查网络或手动填写。"
                }
            }
        }
    }
}

private struct ToggleWithHelp: View {
    let title: String
    @Binding var isOn: Bool
    let explanation: String

    private final class Help: ObservableObject {
        @Published var isPresented = false
    }
    @StateObject private var help = Help()

    var body: some View {
        HStack(spacing: 4) {
            Toggle(title, isOn: $isOn).fixedSize()
            Button { help.isPresented.toggle() } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 13))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(title + "说明")
            .help(explanation)
            .popover(isPresented: $help.isPresented, arrowEdge: .leading) {
                Text(explanation)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 236, alignment: .leading)
                    .padding(14)
            }
        }
    }
}

struct WatermarkInspector: View {
    @ObservedObject var editor: Editor
    private var mark: Watermark { editor.style.studio.watermark ?? Watermark() }
    private var edits: CaptionEdits { editor.document?.captionEdits ?? CaptionEdits() }
    private var enabled: Bool { editor.style.studio.watermark?.enabled == true }

    private func update(_ action: (inout Watermark) -> Void) {
        var next = mark
        action(&next)
        editor.studio { $0.watermark = next }
    }

    private func link<T>(_ key: WritableKeyPath<Watermark,T>) -> Binding<T> {
        Binding(get:{ mark[keyPath:key] },set:{ value in update { $0[keyPath:key] = value } })
    }

    private func override(_ key: WritableKeyPath<CaptionEdits,String>) -> Binding<String> {
        Binding(get:{ edits[keyPath:key] },set:{ value in
            editor.editCaption(typing:true) { $0[keyPath:key] = String(value.prefix(100)) }
        })
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text("拍摄水印").font(.headline)
                Spacer()
                Toggle("显示水印",isOn:Binding(get:{enabled},set:{ value in
                if !value && mark == Watermark() { editor.studio { $0.watermark = nil } }
                else { update { $0.enabled = value } }
            }))
                    .toggleStyle(.switch).controlSize(.small)
            }.padding(.horizontal,14).frame(height:38)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:11) {
                    if let info = editor.photo?.capture {
                        source(info).onAppear { editor.loadNearbyIfNeeded() }
                        ToggleWithHelp(
                            title: "自动查询地点",
                            isOn: Binding(get: { editor.automaticLookup }, set: editor.setAutomaticLookup),
                            explanation: "开启后，打开带 GPS 的照片或批量导出带地名水印的照片时，会将拍摄坐标发给 Apple 地图查询地名。不会上传照片。关闭后仍可手动查询。"
                        )
                        ToggleWithHelp(
                            title: "WGS-84 → GCJ-02",
                            isOn: Binding(get: { editor.convertToGCJ }, set: editor.setConvertToGCJ),
                            explanation: "开启后，查询中国大陆照片的地名和附近地点时，会先将 GPS 坐标转换为 GCJ-02。如果地点有偏移，可关闭此项，改用原始坐标查询。原图和经纬度水印不受影响。"
                        )
                        if let message = editor.lookupMessage { Text(message).font(.caption).foregroundStyle(.orange) }
                        if enabled {
                            Divider()
                            fields(info)
                            Divider()
                            appearance
                        } else {
                            Text("开启后在照片上显示拍摄信息。没有记录的内容可手动填写。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }.controlSize(.small).padding(14).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.background(Color(nsColor:.windowBackgroundColor))
         .onDisappear { editor.endTyping() }
    }

    private func source(_ info: CaptureInfo) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("拍摄信息").fontWeight(.medium)
            let clock = [info.date,info.time,info.offset].compactMap { $0 }.joined(separator:" ")
            Label(clock.isEmpty ? "无拍摄时间" : clock,systemImage:"clock").monospacedDigit()
            if info.digitized { Text("使用 EXIF 数字化时间").font(.caption).foregroundStyle(.secondary) }
            let location = editor.document?.resolvedCaption.location(for:info,mode:mark.place)
            let missing = info.coordinates == nil ? "无地点记录" : "含 GPS 坐标，未写入地名"
            Label(location ?? (editor.lookingUp ? "正在查询地点…" : missing),systemImage:"mappin.and.ellipse").lineLimit(3)
            if mark.place.usesSite, !editor.lookingUp,
               editor.document?.resolvedCaption.selectedSite(for:info,mode:mark.place) == nil {
                if editor.loadingNearby {
                    Text("正在查找附近地点…").font(.caption).foregroundStyle(.secondary)
                } else if !editor.nearbySites.isEmpty {
                    Divider()
                    Text(enabled ? "附近地点 · 点选后写入水印" : "附近地点 · 开启水印后可选")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(editor.nearbySites.prefix(3),id:\.name) { site in
                        Button {
                            editor.editCaption { $0.site = site.name }
                        } label: {
                            HStack {
                                Text(site.name).lineLimit(1)
                                Spacer(minLength:4)
                                Text("约 \(site.meters) 米").font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.borderless).disabled(!enabled)
                    }
                }
            }
        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(11)
            .background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:9))
    }

    @ViewBuilder private func fields(_ info: CaptureInfo) -> some View {
        Picker("时间",selection:link(\.clock)) {
            ForEach(Watermark.Clock.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        if mark.clock != .hidden {
            TextField("自填时间，留空读原图",text:override(\.time),onEditingChanged:{ if !$0 { editor.endTyping() } })
                .textFieldStyle(.roundedBorder)
        }
        Picker("地点",selection:link(\.place)) {
            ForEach(Watermark.Place.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        if mark.place == .gps {
            Text(info.coordinates == nil ? "原图没有 GPS 坐标。" : "精确坐标将直接显示在成品上。")
                .foregroundStyle(.orange).font(.caption)
        } else if mark.place != .hidden {
            if mark.place.usesSite {
                TextField("自填地标或场所，留空自动选择",text:override(\.site),onEditingChanged:{ if !$0 { editor.endTyping() } })
                    .textFieldStyle(.roundedBorder)
                if mark.place == .photo {
                    Text("优先使用照片自带的地点。缺少时显示地图名称和全部关联区域，可能包含街道或门牌。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                TextField("自填地点，留空自动读取",text:override(\.place),onEditingChanged:{ if !$0 { editor.endTyping() } })
                    .textFieldStyle(.roundedBorder)
            }
            if info.coordinates != nil {
                lookup(info).onAppear { editor.loadNearbyIfNeeded() }
                    .onChange(of:mark.place) { _,_ in editor.loadNearbyIfNeeded() }
            }
            if mark.place.usesSite, !editor.lookingUp {
                let missing = editor.document?.resolvedCaption.selectedSite(for:info,mode:mark.place) == nil
                if missing && !editor.loadingNearby && editor.nearbySites.isEmpty {
                    Group {
                        if mark.place == .photo && editor.document?.resolvedCaption.location(for:info,mode:.photo) != nil {
                            Text("照片只记录了地区，可手填具体地点。")
                        } else if mark.place == .photo && editor.document?.resolvedCaption.mapDetails != nil {
                            Text("地图未返回地点名称和关联区域，可手填地点。")
                        } else if info.coordinates == nil {
                            Text("照片未记录具体场所或 GPS，可手填名称。")
                        } else if editor.automaticLookup {
                            Text("未查到具体场所，可重新查询或手填。")
                        } else {
                            Text("自动查询已关闭，可手动查询或填写场所名。")
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                } else if !missing && mark.place != .photo {
                    Text(mark.place == .address ? "显示城市、区县和场所名，省略街道与门牌。" : "显示城市和场所名，优先使用你选择的地点。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        let lines = editor.document?.watermarkLines ?? []
        VStack(alignment:.leading,spacing:4) {
            Text("成品水印").font(.caption).foregroundStyle(.secondary)
            Text(lines.isEmpty ? "暂无内容，请选择或补填时间、地点。" : lines.joined(separator:"\n"))
                .textSelection(.enabled).fontWeight(.medium)
            if edits != CaptionEdits() {
                Button("清除自填和手动查询") {
                    editor.lookupMessage = nil
                    editor.editCaption { $0 = CaptionEdits() }
                    editor.loadNearbyIfNeeded()
                }.disabled(editor.lookingUp)
            }
        }
        Text("手填和选中的地点仅用于当前照片，批量导出逐张读取。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func lookup(_ info: CaptureInfo) -> some View {
        let usesSite = mark.place.usesSite
        return VStack(alignment:.leading,spacing:6) {
            Button {
                if usesSite { editor.lookupPlace(using:PlaceResult.resolveWithSites) }
                else { editor.lookupPlace() }
            } label: {
                let title = editor.automaticLookup ? "重新查询地点" : (usesSite ? "查询地名和附近地点" : "用 Apple 地图查询地名")
                Label(editor.lookingUp || editor.loadingNearby ? "正在查询…" : title,systemImage:"map")
            }.disabled(editor.lookingUp || editor.loadingNearby)
            if !editor.automaticLookup {
                Text("点击查询会将当前照片的坐标发送给 Apple。").font(.caption).foregroundStyle(.secondary)
            }
            let caption = editor.document?.resolvedCaption
            let siteName = mark.place == .photo ? nil : LandmarkName.preferred([caption?.lookupSite],city:info.city)
            let original = mark.place == .photo ? info.photoSite : info.site
            if usesSite && (!editor.nearbySites.isEmpty || siteName != nil || original != nil || !edits.site.isEmpty) {
                Menu("选择具体地点") {
                    Button("恢复自动选择（优先原图）") { editor.editCaption { $0.site = "" } }
                    if let name = original {
                        Button("原图 · " + name) { editor.editCaption { $0.site = name } }
                    }
                    if let name = siteName {
                        Button("地图 · " + name) { editor.editCaption { $0.site = name } }
                    }
                    if !editor.nearbySites.isEmpty {
                        Section("附近地点") {
                            ForEach(editor.nearbySites,id:\.name) { site in
                                Button("\(site.name)　约 \(site.meters) 米") { editor.editCaption { $0.site = site.name } }
                            }
                        }
                    }
                }
                if !editor.nearbySites.isEmpty {
                    Text("附近地点仅供参考，请确认后选择。").foregroundStyle(.secondary).font(.caption)
                }
            }
        }
    }

    @ViewBuilder private var appearance: some View {
        Picker("样式",selection:link(\.theme)) {
            ForEach(Watermark.Theme.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        if mark.theme == .travel {
            Toggle("显示装饰竖线",isOn:Binding(get:{mark.drawsDivider},set:{ value in
                update { $0.showDivider = value }
            }))
        }
        HStack {
            slider("背景不透明度",Binding(get:{mark.fillOpacity},set:{ value in
                update { $0.backgroundOpacity = value }
            }),0...1)
            Button(mark.fillOpacity > 0 ? "透明" : "加底色") {
                update { $0.backgroundOpacity = mark.fillOpacity > 0 ? 0 : 0.68 }
            }
        }
        HStack {
            Text("位置").fontWeight(.medium)
            Spacer()
            Picker("范围",selection:link(\.onCanvas)) {
                Text("照片内").tag(false)
                Text("整张画布").tag(true)
            }.labelsHidden().fixedSize()
        }
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
            ForEach(Watermark.Anchor.allCases,id:\.self) { anchor in
                let selected = mark.custom == nil && mark.anchor == anchor
                Button { update { $0.anchor = anchor; $0.custom = nil } } label: {
                    Text(anchor.rawValue).frame(maxWidth:.infinity,minHeight:23)
                        .background(selected ? Color.accentColor : .primary.opacity(0.06),in:RoundedRectangle(cornerRadius:5))
                        .foregroundStyle(selected ? Color.white : .primary)
                }.buttonStyle(.plain)
            }
        }
        Text("也可直接拖动画布中的水印。").font(.caption).foregroundStyle(.secondary)
        slider("大小",link(\.scale),0.5...2)
        slider("边距",link(\.inset),0...0.2)
        slider("整体不透明度",link(\.opacity),0...1)
        HStack {
            Button("重置水印") { editor.studio { $0.watermark = Watermark() } }
            Spacer()
            Button("撤销") { editor.undo() }.disabled(!editor.canUndo)
            Button("重做") { editor.redo() }.disabled(!editor.canRedo)
        }
    }

    private func slider(_ title: String,_ value: Binding<CGFloat>,_ range: ClosedRange<CGFloat>) -> some View {
        HStack {
            Text(title)
            Slider(value:value,in:range) { active in
                if active { editor.beginSlider() } else { editor.endSlider() }
            }
            Text("\(Int((value.wrappedValue*100).rounded()))%").monospacedDigit().frame(width:44,alignment:.trailing)
        }
    }
}
