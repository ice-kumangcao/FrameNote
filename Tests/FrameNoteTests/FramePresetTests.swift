import AppKit
import SwiftUI
import Testing
import FrameCore
@testable import FrameNote

@MainActor
struct FramePresetTests {
    @Test func sizesAndSamples() async throws {
        let editor = try await StudioTests().session()
        let folder = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"].map { URL(fileURLWithPath: $0) }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        #expect(ShelfView.presets.map(\.name) == FramePreset.allCases.map(\.rawValue))
        for preset in FramePreset.allCases {
            editor.preset(preset.rawValue)
            #expect(editor.style.studio.preset == preset)
            #expect(editor.style.studio.overlay == nil && editor.style.studio.stickers.isEmpty)
            for paper in Paper.quickSizes {
                for horizontal in [false, true] {
                    let size = paper.size(300)
                    let target = horizontal ? CGSize(width: size.height, height: size.width) : size
                    editor.resizeCanvas(target)
                    let doc = try #require(editor.document)
                    let expected = preset.style(for: target)
                    #expect(doc.style.margins == expected.margins)
                    #expect(doc.style.radius == expected.radius && doc.style.borderWidth == expected.borderWidth)
                    #expect(doc.layout.image.width >= target.width * 0.85)
                    #expect(doc.layout.image.height >= target.height * 0.80)
                    let template = FrameTemplate(doc)
                    let restored = try JSONDecoder().decode(FrameTemplate.self, from: JSONEncoder().encode(template))
                    try restored.validate()
                    #expect(restored.style == doc.style)
                    let bytes = try ImageExport(doc).data()
                    let photo = try Photo(.clipboard(bytes), previewLimit: 128)
                    #expect(photo.pixels == target)
                    if preset == .film {
                        let bitmap = try #require(NSBitmapImageRep(data: bytes))
                        let inset = doc.style.margins.left
                        // 横版齿孔在上下，竖版在左右。沿长边只在留白中出现亮色齿孔。
                        func row(_ offset: Int) -> [CGFloat] {
                            (inset..<(Int(max(target.width, target.height)) - inset)).compactMap { i in
                                bitmap.colorAt(x: horizontal ? i : offset, y: horizontal ? offset : i)?
                                    .usingColorSpace(.sRGB)?.redComponent
                            }
                        }
                        let holes = row(inset / 2)
                        #expect(holes.contains { $0 > 0.85 } && holes.contains { $0 < 0.2 })
                        #expect(row(inset / 5).allSatisfy { $0 < 0.2 })
                    }
                    if let folder {
                        try bytes.write(to: folder.appendingPathComponent("\(preset.rawValue)-\(Int(target.width))x\(Int(target.height)).png"))
                    }
                }
            }
        }
        if let folder {
            try sheet(folder, width: 900, height: 1200)
            try sheet(folder, width: 1800, height: 1200)
        }
    }

    private func sheet(_ folder: URL, width: Int, height: Int) throws {
        let names = FramePreset.allCases.map(\.rawValue)
        let images = try names.map { name in
            try Photo(.file(folder.appendingPathComponent("\(name)-\(width)x\(height).png")), previewLimit: 900).preview
        }
        let sheet = Grid(horizontalSpacing: 16, verticalSpacing: 20) {
            ForEach(0..<2) { row in
                GridRow {
                    ForEach(0..<3) { column in
                        let i = row * 3 + column
                        VStack(spacing: 10) {
                            Image(decorative: images[i], scale: 1).resizable().scaledToFit()
                                .frame(width: width > height ? 360 : 260)
                                .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                            Text(names[i]).font(.system(size: 14, weight: .medium))
                        }
                    }
                }
            }
        }.padding(22).foregroundStyle(Color(white: 0.27)).background(Color(white: 0.93))
        let image = try #require(ImageRenderer(content: sheet).cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: folder.appendingPathComponent("Presets-\(width).png"))
    }

    @Test func editsAndUndo() async throws {
        let editor = try await StudioTests().session()
        editor.resizeCanvas(CGSize(width: 900, height: 1200))
        let art = try #require(editor.style.studio.overlay)
        editor.studio { $0.stickers = [Sticker(art)]; $0.watermark = Watermark() }
        let original = editor.style
        editor.preset("薄荷波浪")
        #expect(editor.style.studio.stickers == original.studio.stickers)
        #expect(editor.style.studio.watermark == original.studio.watermark)
        editor.undo()
        #expect(editor.style == original)
        editor.redo()
        #expect(editor.style.studio.preset == .mint)
        editor.change { $0.margins.left = 60; $0.borderWidth = 15 }
        editor.resizeCanvas(CGSize(width: 1800, height: 2400))
        #expect(editor.style.margins.left == 120 && editor.style.borderWidth == 30)
        editor.changeLayout { $0.setFrame(art, pixels: CGSize(width: 900, height: 1200)) }
        #expect(editor.style.studio.preset == nil)
    }
}
