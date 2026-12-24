import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
import FrameCore

struct ExportTests {
    private func decode(_ data: Data, type: UTType = .png) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 4))
    }

    private func sample() throws -> EditDocument {
        let input = try PhotoTests().fixture(.png)
        let photo = try Photo(.clipboard(input), previewLimit: 16)
        return EditDocument(photo: photo)
    }

    @Test func collageUsesOriginalDetailAndOrientation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = folder.appendingPathComponent("detail.png")
        let ctx = try #require(CGContext(data: nil, width: 9216, height: 64, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 9216, height: 64))
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 8500, y: 0, width: 1, height: 64))
        let sink = try #require(CGImageDestinationCreateWithURL(large as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(sink, try #require(ctx.makeImage()), nil)
        try #require(CGImageDestinationFinalize(sink))
        let extra = try Artwork(collageFile: large)
        #expect(extra.image.width == 2048 && extra.size.width == 9216)
        var doc = try sample()
        doc.style.studio.grid = .vertical
        doc.style.studio.canvas = CGSize(width: 9216, height: 128)
        doc.style.studio.gap = 0
        doc.style.studio.others[0] = extra
        let result = try decode(ImageExport(doc).data())
        #expect(try pixel(result, 8500, 96)[0] < 5)
        #expect(try pixel(result, 8501, 96)[0] > 250)

        let rotated = folder.appendingPathComponent("rotated.jpg")
        try PhotoTests().fixture(.jpeg, orientation: 6).write(to: rotated)
        doc.style.studio.canvas = CGSize(width: 120, height: 480)
        doc.style.studio.others[0] = try Artwork(collageFile: rotated)
        let output = try decode(ImageExport(doc).data())
        var mixed = doc.style.studio
        mixed.canvas = nil
        mixed.sizing = .originalCollage
        #expect(mixed.outputSize(for: doc.photo.pixels) == CGSize(width: 240, height: 360))
        mixed.selectGrid(.horizontal)
        #expect(mixed.outputSize(for: doc.photo.pixels) == CGSize(width: 360, height: 240))
        let reference = try decode(ImageExport(EditDocument(photo: Photo(.file(rotated)))).data())
        #expect(try pixel(reference, 60, 40) != pixel(reference, 60, 200))
        for y in [40, 200] {
            let actual = try pixel(output, 60, 240 + y)
            let expected = try pixel(reference, 60, y)
            #expect(zip(actual, expected).allSatisfy { abs(Int($0) - Int($1)) <= 4 })
        }
    }

    @Test func tonePreviewAndExport() throws {
        var doc = try EditDocument(photo: Photo(.clipboard(PhotoTests().fixture(.png))))
        doc.style.studio.grid = .vertical
        doc.style.studio.canvas = CGSize(width: 240, height: 240)
        doc.style.studio.gap = 0
        let original = try decode(ImageExport(doc).data())
        var tone = PhotoTone()
        tone.exposure = 0.3
        tone.brightness = 0.1
        tone.contrast = 0.1
        tone.warmth = 0.2
        tone.saturation = -1
        tone.sharpness = 0.6
        doc.style.studio.placements[1].tone = tone
        let output = try decode(ImageExport(doc).data())
        #expect(try pixel(original, 40, 30) == pixel(output, 40, 30))
        let gray = try pixel(output, 40, 160)
        #expect(abs(Int(gray[0]) - Int(gray[2])) < 4 && gray[3] == 255)
        #expect(try pixel(output, 200, 160)[3] == 0)
        let ctx = try #require(CGContext(data: nil, width: 240, height: 240, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: 240)
        ctx.scaleBy(x: 1, y: -1)
        CanvasRenderer.draw(doc.photo.preview, pixels: doc.photo.pixels, style: doc.style, in: ctx)
        let screen = try pixel(#require(ctx.makeImage()), 40, 160)
        #expect(zip(screen, gray).allSatisfy { abs(Int($0) - Int($1)) < 4 })
        doc.style.studio.placements[1].resetCrop()
        #expect(doc.style.studio.placements[1].tone == tone)
    }

    @Test func singlePhotoToneControls() throws {
        var doc = try EditDocument(photo: Photo(.clipboard(PhotoTests().fixture(.png))))
        func sample(_ change: (inout PhotoTone) -> Void) throws -> [UInt8] {
            var tone = PhotoTone()
            change(&tone)
            doc.style.studio.placements[0].tone = tone
            return try pixel(decode(ImageExport(doc).data()), 20, 20)
        }
        let original = try sample { _ in }
        let warm = try sample { $0.warmth = 1 }
        #expect(warm[0] > original[0] && warm[2] < original[2])
        let dim = try sample { $0.exposure = -1 }
        #expect(dim[1] < original[1])
        let bright = try sample { $0.brightness = 0.25 }
        #expect(bright[1] > original[1])
        let flat = try sample { $0.contrast = -1 }
        #expect(flat[0] == flat[2] && abs(Int(flat[0]) - 128) <= 1)
        let edge = try sample {
            $0.exposure = 2
            $0.contrast = 1
            $0.saturation = 1
            $0.warmth = -1
            $0.sharpness = 1
        }
        #expect(edge[3] == 255)
    }

    @Test func fullSizePNG() throws {
        var document = try sample()
        #expect(document.photo.preview.width == 16)
        document.style.studio.sizing = .expanded
        document.style.margins = Margins(top: 5, bottom: 65, left: 10, right: 40)
        document.style.borderWidth = 4
        document.style.radius = 12
        document.style.borderColor = RGBA(1, 0, 0)
        var title = TextLayer(content: "图注 ABC", position: CGPoint(x: 140, y: 164))
        title.fontSize = 30
        title.rotation = 5
        document.layers = [title]
        var phases: [ImageExport.Stage] = []
        let bytes = try ImageExport(document).data { phases.append($0) }
        #expect(phases == [.reading, .drawing, .encoding])
        let image = try decode(bytes)
        #expect(image.width == 298 && image.height == 198)
        #expect(try pixel(image, 0, 0)[3] == 0)
        #expect(try pixel(image, 11, 50) == [255, 0, 0, 255])
        #expect(try pixel(image, 80, 50)[3] == 255)
        #expect(try pixel(image, 220, 50)[3] == 0)
        var textVisible = false
        for y in stride(from: 146, through: 184, by: 3) {
            for x in stride(from: 70, through: 210, by: 3) {
                if try pixel(image, x, y)[3] > 0 { textVisible = true; break }
            }
            if textVisible { break }
        }
        #expect(textVisible)
        #expect(image.colorSpace?.name == CGColorSpace.sRGB)
    }

    @Test func jpegQualityAndMatte() throws {
        var doc = try sample()
        doc.style.studio.sizing = .expanded
        doc.style.margins = Margins(all: 48)
        doc.style.background = RGBA(0, 0, 1, 0.5)
        let options = ExportOptions(format: .jpeg, quality: 98, matte: RGBA(1, 0, 0))
        let bytes = try ImageExport(doc, options: options).data()
        let image = try decode(bytes, type: .jpeg)
        #expect(image.width == 336 && image.height == 216)
        let rgb = try pixel(image, 10, 10)
        #expect((120...136).contains(rgb[0]) && rgb[1] < 6 && (120...136).contains(rgb[2]))
        #expect(rgb[3] == 255)
        #expect(image.colorSpace?.name == CGColorSpace.sRGB)
        var low = options
        low.quality = 10
        let compressed = try ImageExport(doc, options: low).data()
        #expect(compressed != bytes)
    }

    @Test(arguments: 1...8)
    func cameraOrientation(_ orientation: Int) throws {
        let data = try PhotoTests().fixture(.jpeg, orientation: orientation)
        let photo = try Photo(.clipboard(data))
        let image = try decode(ImageExport(EditDocument(photo: photo)).data())
        #expect(image.width == photo.preview.width && image.height == photo.preview.height)
        for x in [15, image.width - 15] {
            for y in [15, image.height - 15] {
                let expected = try pixel(photo.preview, x, y)
                let actual = try pixel(image, x, y)
                #expect(zip(expected, actual).allSatisfy { abs(Int($0) - Int($1)) <= 4 })
            }
        }
    }

    @Test func largeImageAndMemoryGuard() throws {
        let ctx = try #require(CGContext(data: nil, width: 9000, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 0.5, green: 0.7, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(x: 8001, y: 0, width: 1, height: 80))
        let raw = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, raw, nil)
        #expect(CGImageDestinationFinalize(dest))
        var doc = try EditDocument(photo: Photo(.clipboard(data as Data), previewLimit: 300))
        #expect(doc.photo.preview.width == 300)
        let image = try decode(ImageExport(doc).data())
        #expect(image.width == 9000)
        #expect(try pixel(image, 8001, 40)[3] == 255)
        #expect(try pixel(image, 8000, 40)[3] == 0)
        #expect(image.colorSpace?.name == CGColorSpace.sRGB)
        doc.style.studio.sizing = .expanded
        doc.style.margins = Margins(all: 20000)
        #expect(throws: ExportError.memory) { try ImageExport(doc).data() }
        doc.style.margins = Margins(all: 32768)
        #expect(throws: ExportError.tooLarge) { try ImageExport(doc).data() }
    }

    @Test func fileSafetyAndErrors() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.png")
        let data = try PhotoTests().fixture(.png)
        try data.write(to: original)
        let job = try ImageExport(EditDocument(photo: Photo(.file(original))))
        let bytes = try job.data()
        let alias = dir.appendingPathComponent("alias.png")
        try fm.createSymbolicLink(at: alias, withDestinationURL: original)
        let hardLink = dir.appendingPathComponent("linked.png")
        try fm.linkItem(at: original, to: hardLink)
        for url in [original, alias, hardLink] {
            #expect(throws: ExportError.original) { try job.write(bytes, to: url) }
        }
        let output = dir.appendingPathComponent("result.png")
        try job.write(bytes, to: output)
        #expect(try Data(contentsOf: output) == bytes)
        #expect(throws: (any Error).self) { try job.write(bytes, to: dir.appendingPathComponent("missing/out.png")) }
        #expect(try Data(contentsOf: original) == data)
        try fm.moveItem(at: original, to: dir.appendingPathComponent("moved.png"))
        #expect(throws: ExportError.unavailable) { try job.data() }
        try data.write(to: original)
        #expect(throws: ExportError.changed) { try job.data() }
    }
}
