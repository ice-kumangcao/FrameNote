import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import FrameCore

struct PhotoEditingTests {
    private func sample(_ gray: CGFloat = 0.5, lines: Bool = false) throws -> CGImage {
        let ctx = try RetouchPalette.bitmap(240, 180)
        ctx.setFillColor(gray: gray, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
        if lines {
            ctx.setFillColor(gray: 0, alpha: 1)
            for x in stride(from: 0, to: 240, by: 2) { ctx.fill(CGRect(x: x,y: 0,width: 1,height: 180)) }
        }
        return try #require(ctx.makeImage())
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let ctx = try RetouchPalette.bitmap(1,1)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: -x, y: y+1-image.height, width: image.width, height: image.height))
        return (0...3).map { Int(ctx.data!.assumingMemoryBound(to: UInt8.self)[$0]) }
    }

    @Test func autoAndAdvancedColor() throws {
        #expect(try PhotoTone.automatic(sample(0.12)).exposure > 0)
        #expect(try PhotoTone.automatic(sample(0.9)).exposure < 0)
        let source = try sample()
        for filter in PhotoFilter.allCases {
            let tone = filter.tone
            #expect(tone.valid)
            #expect(try JSONDecoder().decode(PhotoTone.self, from: JSONEncoder().encode(tone)) == tone)
            #expect(filter.thumbnail(source) != nil)
        }
        let old = try JSONDecoder().decode(PhotoTone.self, from: Data(#"{"exposure":0.4,"contrast":0.2}"#.utf8))
        #expect(old.exposure == 0.4 && old.vignette == 0 && old.highlights == 0)
        func red(_ key: WritableKeyPath<PhotoTone,CGFloat>, _ value: CGFloat) throws -> Int {
            var t = PhotoTone()
            t[keyPath:key] = value
            return try pixel(#require(t.render(source, preview: false)), 3, 4)[0]
        }
        let baseline = try pixel(source,3,4)[0]
        #expect(try red(\.highlights, -1) < baseline)
        #expect(try red(\.shadows, 1) > baseline)
        #expect(try red(\.vignette, 1) < baseline)
        #expect(try red(\.tint, 1) > baseline)
        var grain = PhotoTone()
        grain.grain = 1
        let first = try #require(grain.render(source, preview: false))
        let second = try #require(grain.render(source, preview: false))
        #expect(try pixel(first,80,32) == pixel(second,80,32))
        #expect(try pixel(first,80,32) != pixel(first,81,32))
    }

    @Test func localBrushAndErase() throws {
        let source = try sample(1, lines: true)
        var p = Placement()
        var edits = PhotoRetouch()
        for (kind, y) in [(BrushStroke.Kind.mosaic, 0.2), (.blur, 0.5), (.ink, 0.8)] {
            edits.strokes.append(BrushStroke(kind: kind, width: 0.18, color: RGBA(1,0,0),
                points: [CGPoint(x: 0.25,y: y),CGPoint(x: 0.75,y: y)]))
        }
        edits.strokes.append(BrushStroke(kind: .erase, width: 0.1, color: .clear, points: [CGPoint(x: 0.5,y: 0.8)]))
        p.retouch = edits
        let image = try p.processed(source, preview: false).0
        #expect(try pixel(image,22,90) == pixel(source,22,90))
        #expect(try pixel(image,120,144) == pixel(source,120,144))
        #expect(try pixel(image,90,144) == [255,0,0,255])
        #expect(try pixel(image,80,36) == pixel(image,81,36))
        #expect(try (50...205).contains(pixel(image,80,90)[0]))
    }

    @Test func previewCacheKeepsBrushCoordinatesAndFullExport() throws {
        let ctx = try RetouchPalette.bitmap(3072, 768)
        let source = try #require(ctx.makeImage())
        var p = Placement()
        var edits = PhotoRetouch()
        edits.strokes = [BrushStroke(kind: .ink, width: 0.1, color: RGBA(1,0,0), points: [CGPoint(x: 0.25, y: 0.75)])]
        p.retouch = edits
        let preview = try p.processed(source, preview: true).0
        #expect(preview.width == 2048 && preview.height == 512)
        #expect(try pixel(preview,512,384) == [255,0,0,255])
        p.zoom = 2
        #expect(try p.processed(source, preview: true).0 === preview)
        let output = try p.processed(source, preview: false).0
        #expect(output.width == 3072 && output.height == 768)
        #expect(try pixel(output,768,576) == [255,0,0,255])
        p.retouch?.strokes[0].color = .white
        #expect(try pixel(p.processed(source, preview: true).0,512,384) == [255,255,255,255])
    }

    @Test func portraitMaskPreservesSubject() throws {
        var p = Placement()
        var edits = PhotoRetouch()
        edits.person = PersonMask(width: 2, height: 2, bytes: Data([255,255,0,0]))
        edits.blur = 1
        p.retouch = edits
        let source = try sample(1, lines: true)
        let image = try p.processed(source, preview: false).0
        #expect(try pixel(image,120,10) == pixel(source,120,10))
        #expect(try (50...205).contains(pixel(image,120,170)[0]))
    }

    @Test func cropBrushExportAndTemplate() throws {
        var doc = try EditDocument(photo: Photo(.clipboard(PhotoTests().fixture(.png))))
        var selection = PhotoCrop()
        selection.rect = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
        var edits = PhotoRetouch()
        edits.strokes = [BrushStroke(kind: .ink, width: 0.2, color: RGBA(1,0,0), points: [CGPoint(x: 0.375,y: 0.25)])]
        doc.style.studio.placements[0].selection = selection
        doc.style.studio.placements[0].retouch = edits
        let result = try Photo(.clipboard(ImageExport(doc).data()))
        #expect(result.pixels == CGSize(width: 120, height: 120))
        #expect(try pixel(result.preview,30,30) == [255,0,0,255])
        #expect(try pixel(result.preview,90,60)[3] == 0)
        let recipe = try JSONDecoder().decode(FrameTemplate.self, from: JSONEncoder().encode(FrameTemplate(doc)))
        try recipe.validate()
        #expect(recipe.style.studio.placements[0].selection == selection)
        #expect(recipe.style.studio.placements[0].retouch == nil)
        doc.style.studio.canvas = CGSize(width: 600,height: 800)
        #expect(doc.layout.size == doc.style.studio.canvas)
        doc.style.studio.placements[0].selection?.rect.origin.x = -1
        #expect(throws: PhotoError.self) { try FrameTemplate(doc).validate() }
    }

    @Test func editedCollageExportsAfterSwap() throws {
        let bytes = try PhotoTests().fixture(.png)
        var doc = try EditDocument(photo: Photo(.clipboard(bytes)))
        var studio = Studio()
        studio.gap = 0
        studio.selectGrid(.vertical)
        studio.others[0] = try Artwork(data: bytes, name: "附图")
        var selection = PhotoCrop()
        selection.rect = CGRect(x: 0, y: 0.25, width: 1, height: 0.5)
        var edits = PhotoRetouch()
        edits.strokes = [BrushStroke(kind: .ink, width: 0.1, color: RGBA(1,0,0), points: [CGPoint(x: 0.25,y: 0.5)])]
        studio.placements[1].selection = selection
        studio.placements[1].retouch = edits
        studio.placements[1].tone = PhotoFilter.mono.tone
        for swapped in [false,true] {
            if swapped { studio.swapCells(0,1) }
            doc.style.studio = studio
            let result = try Photo(.clipboard(ImageExport(doc).data()))
            #expect(result.pixels == CGSize(width: 240, height: 180))
            let y = swapped ? 30 : 150
            #expect(try pixel(result.preview,60,y) == [255,0,0,255])
            let gray = try pixel(result.preview,15,y)
            #expect(gray[0] == gray[1] && gray[1] == gray[2])
            #expect(try pixel(result.preview,60,90) == pixel(doc.photo.preview,60,60))
        }
    }

    @Test func rotateAndRetouchOrientedJPEG() throws {
        var doc = try EditDocument(photo: Photo(.clipboard(PhotoTests().fixture(.jpeg, orientation: 6))))
        var edits = PhotoRetouch()
        edits.strokes = [BrushStroke(kind: .ink, width: 0.2, color: RGBA(1,0,0), points: [CGPoint(x: 0.25, y: 0.375)])]
        doc.style.studio.placements[0].retouch = edits
        let first = try Photo(.clipboard(ImageExport(doc).data()))
        #expect(first.pixels == CGSize(width: 120, height: 240))
        #expect(try pixel(first.preview,30,90) == [255,0,0,255])
        #expect(try pixel(first.preview,90,190) == pixel(doc.photo.preview,90,190))
        var crop = PhotoCrop()
        crop.angle = 15
        doc.style.studio.placements[0].selection = crop
        let next = try Photo(.clipboard(ImageExport(doc).data()))
        for x in [1,118] {
            for y in [1,238] { #expect(try pixel(next.preview,x,y)[3] == 255) }
        }
    }
}
