import Testing
import Foundation
import FrameCore

struct StudioGeometryTests {
    @Test func cropAndRotation() {
        let source = CGSize(width:800,height:400)
        let box = CGRect(x:0,y:0,width:400,height:600)
        var crop = Placement()
        #expect(crop.scale(source:source,in:box) == 1.5)
        crop.offset = CGPoint(x:3,y:2)
        #expect(crop.displacement(source:source,in:box) == CGPoint(x:400,y:0))
        crop.angle = 90
        #expect(abs(crop.scale(source:source,in:box)-1) < 0.001)
        crop.fit = .contain
        #expect(abs(crop.scale(source:source,in:box)-0.75) < 0.001)
    }

    @Test func collageAndMasks() throws {
        var doc = try EditDocument(photo:Photo(.clipboard(PhotoTests().fixture(.png))))
        doc.style.studio.canvas = CGSize(width:384,height:512)
        doc.style.margins = Margins(all:20)
        doc.style.studio.grid = .four
        doc.style.studio.others[0] = try Artwork(data:PhotoTests().fixture(.jpeg),name:"第二张")
        #expect(doc.style.studio.cells(doc.layout.image).count == 4)
        #expect(FrameTemplate(doc).style.studio.others[0] == nil)
        for shape in Shape.allCases {
            doc.style.studio.shape = shape
            let result = try ImageExport(doc).data()
            #expect(try Photo(.clipboard(result)).pixels == doc.layout.size)
        }
        for surface in Surface.allCases {
            doc.style.studio.surface = surface
            doc.style.studio.background = doc.style.studio.others[0]
            let data = try ImageExport(doc).data()
            #expect(!data.isEmpty)
        }
    }
}
