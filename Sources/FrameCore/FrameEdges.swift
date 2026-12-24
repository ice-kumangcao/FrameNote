import CoreGraphics
import Foundation

public extension Artwork {
    // 分段坐标与具体版本的内置图案对应，避免误用在同名导入素材上。
    var hasEdgeGuides: Bool {
        size == CGSize(width: 1024, height: 1536)
            && ((name == "SeaBreeze" && data.count == 1_207_188)
                || (name == "IslandPost" && data.count == 1_306_909)
                || (name == "Christmas" && data.count == 1_475_734)
                || (name == "SnowParade" && data.count == 1_340_154))
    }
}

public extension Studio {
    var extendsEdges: Bool {
        overlay?.hasEdgeGuides == true && !nineSlice && (extendEdges ?? (mode == .original))
    }

    var fillsCanvas: Bool { nineSlice || extendsEdges }
}

extension CanvasRenderer {
    /// 固定小熊、文字和蝴蝶结的比例，只延展图案之间的空隙。长灯串镜像接续。
    static func extendedFrame(_ art: Artwork, _ dest: CGRect, _ ctx: CGContext) {
        let src = art.size
        let scale = min(dest.width / src.width, dest.height / src.height)
        let width = dest.width / scale, height = dest.height / scale
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setShouldAntialias(false)

        func patch(_ from: CGRect, _ to: CGRect, mirror: Bool = false) {
            guard let image = art.image.cropping(to: from) else { return }
            ctx.saveGState()
            if mirror {
                ctx.translateBy(x: 2 * to.midX, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            paint(image, in: to, ctx)
            ctx.restoreGState()
        }
        if height > src.height + 0.001 {
            // 竖向仅增加两段空隙，保留上方装饰和底部完整插画。
            let y: [CGFloat]
            switch art.name {
            case "SeaBreeze", "IslandPost": y = [0,390,570,890,990,1536]
            case "Christmas": y = [0,576,604,886,924,1536]
            default: y = [0,475,505,872,912,1536]
            }
            let extra = (height - src.height) / 2
            for i in 0..<5 {
                let part = CGRect(x:0,y:y[i],width:src.width,height:y[i+1]-y[i])
                var target = part
                target.origin.y += CGFloat(i/2) * extra
                if i % 2 == 1 { target.size.height += extra }
                patch(part, target)
            }
            return
        }

        func row(_ y: CGFloat, _ end: CGFloat, _ edges: [CGFloat], repeating: Bool = false) {
            let extra = (width - src.width) / CGFloat((edges.count - 1) / 2)
            for i in 0..<(edges.count - 1) {
                let part = CGRect(x:edges[i],y:y,width:edges[i+1]-edges[i],height:end-y)
                let x = part.minX + CGFloat(i/2) * extra
                let span = part.width + (i % 2 == 1 ? extra : 0)
                // 奇数段保证最后一段与原图方向一致。
                let count = repeating && i % 2 == 1 ? min(31, 1 + 2 * Int(span / part.width / 2)) : 1
                let step = span / CGFloat(count)
                for j in 0..<count {
                    let to = CGRect(x:x+CGFloat(j)*step,y:y,width:step,height:end-y)
                    patch(part, to, mirror:j % 2 == 1)
                }
            }
        }
        switch art.name {
        case "SeaBreeze":
            // 镜像接续海浪，避开椰树、太阳、螃蟹和小熊。
            row(0,1536,[0,400,680,1024],repeating:true)
        case "IslandPost":
            // 仅延展邮戳和飞机之间、相机和花丛之间的空白。
            row(0,1536,[0,400,540,1024],repeating:true)
        case "Christmas":
            row(0,768,[0,231,350,675,830,1024],repeating:true)
            row(768,1320,[0,301,305,630,670,1024])
            row(1320,1450,[0,301,305,713,718,1024])
            row(1450,1536,[0,301,305,689,696,1024])
        default:
            row(0,768,[0,196,413,608,823,1024],repeating:true)
            row(768,1536,[0,304,334,677,710,1024],repeating:true)
        }
    }
}
