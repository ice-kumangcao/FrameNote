import Foundation
import Testing
import FrameCore

struct CollageTests {
    @Test func originalCollagePixels() throws {
        let pixels = CGSize(width: 4000, height: 3000)
        var studio = Studio()
        studio.gap = 0
        studio.selectGrid(.four)
        #expect(studio.outputSize(for: pixels) == CGSize(width: 8000, height: 6000))
        studio.selectGrid(.nine)
        #expect(studio.outputSize(for: pixels) == CGSize(width: 12000, height: 9000))
        studio.selectGrid(.six)
        #expect(studio.outputSize(for: pixels) == CGSize(width: 12000, height: 6000))
        studio.arrangement = .column
        #expect(studio.outputSize(for: pixels) == CGSize(width: 4000, height: 18000))
        studio.gap = 16
        studio.arrangement = .row
        #expect(studio.outputSize(for: pixels) == CGSize(width: 24080, height: 3000))
        for mode in GridMode.allCases where mode != .one {
            studio.selectGrid(mode)
            for preset in CollagePreset.choices(for: mode) {
                studio.setPreset(preset)
                let size = try #require(studio.outputSize(for: pixels))
                let plan = studio.plan(in: size, primary: pixels)
                let layout = plan.geometry(in: CGRect(origin: .zero, size: size), gap: studio.gap)
                #expect(layout.cells.count == mode.count)
                let divider = try #require(layout.dividers.first)
                studio.partition = plan.moving(divider, by: CGPoint(x: 90, y: 90))
                #expect(studio.outputSize(for: pixels) == size)
            }
        }
    }

    @Test func layoutsCoverCanvasWithoutOverlap() {
        for mode in GridMode.allCases {
            for layout in CollageLayout.allCases {
                var studio = Studio()
                studio.grid = mode
                studio.arrangement = layout
                for frame in [CGRect(x: 3, y: 7, width: 641, height: 405),
                              CGRect(x: 5, y: 4, width: 401, height: 621),
                              CGRect(x: 0, y: 0, width: 1, height: 1)] {
                    for gap: CGFloat in [0, 17, 65535] {
                        studio.gap = gap
                        let cells = studio.cells(frame)
                        #expect(cells.count == mode.count)
                        for (i, rect) in cells.enumerated() {
                            #expect(rect.width > 0 && rect.height > 0)
                            #expect(frame.insetBy(dx: -0.001, dy: -0.001).contains(rect))
                            for other in cells.prefix(i) {
                                let overlap = rect.intersection(other)
                                #expect(overlap.isNull || overlap.width * overlap.height < 0.001)
                            }
                        }
                        if gap == 0 {
                            let area = cells.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
                            #expect(abs(area - frame.width * frame.height) < 0.001)
                        }
                    }
                }
            }
        }
    }

    @Test func templateCompatibilityAndValidation() throws {
        let photo = try Photo(.clipboard(PhotoTests().fixture(.png)))
        var template = FrameTemplate(EditDocument(photo: photo))
        template.style.studio.grid = .four
        template.style.studio.placements = Array(repeating: Placement(), count: 4)
        template.style.studio.others = [nil, nil, nil]
        template.style.studio.placements[3].angle = 90
        let old = try JSONDecoder().decode(FrameTemplate.self, from: JSONEncoder().encode(template))
        try old.validate()
        let style = old.resolvedStyle(for: photo.pixels)
        #expect(style.studio.placements.count == 9 && style.studio.others.count == 8)
        #expect(style.studio.placements[3].angle == 90)
        template.style.studio.grid = .nine
        #expect(throws: PhotoError.self) { try template.validate() }
        template.style = style
        template.style.studio.swapCells(0, 3)
        template.style.studio.grid = .horizontal
        #expect(throws: PhotoError.self) { try template.validate() }
    }
}

extension CollageTests {
    @Test func presetDividersStayInsideFrame() throws {
        for mode in GridMode.allCases where mode != .one {
            for preset in CollagePreset.choices(for: mode) {
                let plan = try #require(preset.plan(for: mode))
                #expect(plan.valid(for: mode.count))
                for gap: CGFloat in [0, 18, 65535] {
                    let box = CGRect(x: 14, y: 21, width: 607, height: 389)
                    let layout = plan.geometry(in: box, gap: gap)
                    #expect(layout.dividers.count == mode.count - 1)
                    for line in layout.dividers {
                        for delta: CGFloat in [-1000, 1000] {
                            let moved = plan.moving(line, by: CGPoint(x: delta, y: delta))
                            #expect(moved.valid(for: mode.count))
                            let cells = moved.geometry(in: box, gap: gap).cells
                            #expect(cells.count == mode.count)
                            var area: CGFloat = 0
                            for (i, rect) in cells.enumerated() {
                                #expect(rect.width > 0 && rect.height > 0 && box.contains(rect))
                                area += rect.width * rect.height
                                for prior in cells.prefix(i) {
                                    let common = rect.intersection(prior)
                                    #expect(common.isNull || common.width * common.height < 0.001)
                                }
                            }
                            if gap == 0 { #expect(abs(area - box.width * box.height) < 0.001) }
                        }
                    }
                }
            }
        }
    }

    @Test func customPlanAndToneTemplate() throws {
        var doc = try EditDocument(photo: Photo(.clipboard(PhotoTests().fixture(.png))))
        doc.style.studio.grid = .three
        doc.style.studio.setPreset(.left)
        doc.style.studio.gap = 0
        let plan = try #require(doc.style.studio.partition)
        let first = try #require(plan.geometry(in: doc.layout.image, gap: 0).dividers.first)
        let custom = plan.moving(first, by: CGPoint(x: 12, y: 0))
        doc.style.studio.partition = custom
        var tone = PhotoTone()
        tone.saturation = -1
        doc.style.studio.placements[1].tone = tone
        let data = try JSONEncoder().encode(FrameTemplate(doc))
        var recipe = try JSONDecoder().decode(FrameTemplate.self, from: data)
        try recipe.validate()
        let result = recipe.resolvedStyle(for: CGSize(width: 480, height: 240))
        #expect(result.studio.partition == custom && result.studio.placements[1].tone == tone)
        let cells = result.studio.cells(CGRect(x: 0, y: 0, width: 480, height: 240))
        #expect(cells[0].width == 322 && cells[0].height == 240)
        recipe.style.studio.grid = .four
        #expect(throws: PhotoError.self) { try recipe.validate() }
        recipe.style.studio.grid = .three
        recipe.style.studio.placements[1].tone?.contrast = 2
        #expect(throws: PhotoError.self) { try recipe.validate() }
    }
}
