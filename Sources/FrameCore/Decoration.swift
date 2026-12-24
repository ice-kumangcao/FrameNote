import CoreGraphics
import ImageIO
import CoreImage
import Foundation

extension CanvasRenderer {
    static func paint(_ image:CGImage, in rect:CGRect, _ ctx:CGContext) {
        ctx.saveGState()
        ctx.translateBy(x:rect.minX,y:rect.maxY)
        ctx.scaleBy(x:1,y:-1)
        ctx.draw(image,in:CGRect(origin:.zero,size:rect.size))
        ctx.restoreGState()
    }

    static func fitted(_ source:CGSize,_ rect:CGRect,cover:Bool) -> CGRect {
        let x = rect.width/source.width, y = rect.height/source.height
        let s = cover ? max(x,y) : min(x,y)
        let w = s*source.width, h = s*source.height
        return CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h)
    }

    static func sliced(_ art:Artwork,_ dest:CGRect,_ ctx:CGContext) {
        let src = art.size
        let s = min(dest.width/src.width,dest.height/src.height)
        func edges(_ n:CGFloat) -> [CGFloat] { [0,(n*0.25).rounded(),(n*0.75).rounded(),n] }
        let x = edges(src.width), y = edges(src.height)
        let u = [0,(x[1]*s).rounded(),dest.width-((x[3]-x[2])*s).rounded(),dest.width]
        let v = [0,(y[1]*s).rounded(),dest.height-((y[3]-y[2])*s).rounded(),dest.height]
        for i in 0..<3 {
            for j in 0..<3 {
                let r = CGRect(x:x[i], y:y[j], width:x[i+1]-x[i],height:y[j+1]-y[j])
                if let patch = art.image.cropping(to:r) {
                    paint(patch,in:CGRect(x:u[i],y:v[j],width:u[i+1]-u[i],height:v[j+1]-v[j]),ctx)
                }
            }
        }
    }

    static func shape(_ r:CGRect, radius:CGFloat, kind:Shape) -> CGPath {
        let p = CGMutablePath()
        func pt(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:r.minX+x*r.width,y:r.minY+y*r.height) }
        switch kind {
        case .rect: return path(r,radius:min(radius,min(r.width,r.height)/2))
        case .softWave: return softWave(r)
        case .oval: return CGPath(ellipseIn:r,transform:nil)
        case .heart:
            p.move(to:pt(0.5,0.98))
            p.addCurve(to:pt(0.5,0.2),control1:pt(-0.54,0.28),control2:pt(0.32,-0.19))
            p.addCurve(to:pt(0.5,0.98),control1:pt(0.68,-0.19),control2:pt(1.54,0.28))
        case .star:
            for i in 0..<10 {
                let a = CGFloat(i) * .pi/5, d:CGFloat = i%2 == 0 ? 0.5 : 0.26
                let v = pt(0.5+d*sin(a),0.5-d*cos(a))
                if i == 0 { p.move(to:v) } else { p.addLine(to:v) }
            }
        default:
            let d = min(r.width,r.height)/55
            for side in 0..<4 {
                let length = side%2 == 0 ? r.width : r.height
                let n = min(500,Int(length/d/2))
                for k in 0...n*12 {
                    let t = CGFloat(k)/CGFloat(n*12)
                    let wave = sin(.pi*CGFloat(k%12)/12)
                    let off = d * (kind == .stamp ? wave : kind == .wave ? wave*wave : abs(sin(CGFloat(k*791+side*17)))*0.8)
                    let q:CGPoint
                    switch side {
                    case 0:q = pt(t,off/r.height)
                    case 1:q = pt(1-off/r.width,t)
                    case 2:q = pt(1-t,1-off/r.height)
                    default:q = pt(off/r.width,1-t)
                    }
                    if side == 0 && k == 0 { p.move(to:q) } else { p.addLine(to:q) }
                }
            }
        }
        p.closeSubpath()
        return p
    }

    static func ornaments(_ kind:Trim,_ r:CGRect,_ color:RGBA,_ ctx:CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let d = min(r.width,r.height)/30
        if kind == .film {
            for x in [r.minX,r.maxX-d*2] {
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x:x,y:r.minY,width:2*d,height:r.height))
                ctx.setFillColor(CGColor(gray:0.97,alpha:1))
                for i in 0..<min(400,Int(r.height/(2*d))) {
                    ctx.fill(CGRect(x:x+d*0.4,y:r.minY+d*(0.5+CGFloat(i)*2),width:d*1.2,height:d))
                }
            }
        } else if kind == .tape {
            for (x,y,angle) in [(r.minX,r.minY,-0.65),(r.maxX,r.minY,0.65),(r.maxX,r.maxY,-0.65),(r.minX,r.maxY,0.65)] {
                ctx.saveGState()
                ctx.translateBy(x:x,y:y)
                ctx.rotate(by:angle)
                ctx.setFillColor(CGColor(srgbRed:0.93,green:0.82,blue:0.63,alpha:0.83))
                ctx.fill(CGRect(x:-d*3,y:-d,width:d*6,height:d*2))
                ctx.restoreGState()
            }
        } else if kind == .doodle {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(d*0.12)
            for i in 1...2 {
                ctx.translateBy(x:r.midX,y:r.midY)
                ctx.rotate(by:i == 1 ? 0.009 : -0.018)
                ctx.translateBy(x:-r.midX,y:-r.midY)
                ctx.stroke(r.insetBy(dx:d*0.3,dy:d*0.3))
            }
        }
    }

    private static let ci = CIContext(options:[.cacheIntermediates:false])

    static func backdrop(_ s:Studio,_ r:CGRect,_ source:CGImage,_ orientation:CGImagePropertyOrientation,_ ctx:CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let d = max(r.width,r.height)/35
        switch s.surface {
        case .plain: break
        case .picture:
            if let bg = s.background { paint(bg.image,in:fitted(bg.size,r,cover:true),ctx) }
        case .blur:
            let base = CIImage(cgImage:source).oriented(orientation)
            let factor = min(1,1024/max(base.extent.width,base.extent.height))
            let small = base.transformed(by:CGAffineTransform(scaleX:factor,y:factor))
            let blurred = small.clampedToExtent().applyingGaussianBlur(sigma:18)
            if let bg = ci.createCGImage(blurred,from:small.extent) { paint(bg,in:fitted(small.extent.size,r,cover:true),ctx) }
        case .gradient:
            if let g = CGGradient(colorsSpace: CGColorSpace(name:CGColorSpace.sRGB),
                                  colors:[s.accent.cgColor,CGColor(gray:1,alpha:0)] as CFArray,locations:nil) {
                ctx.drawLinearGradient(g,start:.zero,end:CGPoint(x:r.width,y:r.height),options:[])
            }
        case .grid,.dots,.paper,.tile:
            let step = s.surface == .tile ? d*5 : d
            ctx.setFillColor(s.accent.cgColor)
            ctx.setAlpha(s.surface == .tile ? 1 : 0.42)
            if s.surface == .paper {
                ctx.setFillColor(CGColor(srgbRed:0.94,green:0.85,blue:0.68,alpha:1))
                ctx.fill(r)
                ctx.setFillColor(CGColor(gray:0.38,alpha:0.3))
                for i in 1...5000 {
                    ctx.fill(CGRect(x:r.width*abs(sin(CGFloat(i*1423))),y:r.height*abs(sin(CGFloat(i*7649))),width:d*0.16,height:d*0.025))
                }
            } else {
                for x in stride(from: CGFloat(0), to:r.width, by:step) {
                    if s.surface == .grid { ctx.fill(CGRect(x:x,y:0,width:step/30,height:r.height)) }
                    for y in stride(from:CGFloat(0),to:r.height,by:step) {
                        if s.surface == .dots { ctx.fillEllipse(in:CGRect(x:x,y:y,width:step/6,height:step/6)) }
                        if s.surface == .grid && x == 0 { ctx.fill(CGRect(x:0,y:y,width:r.width,height:step/30)) }
                        if s.surface == .tile, let art = s.background {
                            paint(art.image,in:fitted(art.size,CGRect(x:x,y:y,width:step,height:step),cover:false),ctx)
                        }
                    }
                }
            }
        }
    }

    static func drawSticker(_ item:Sticker,_ size:CGSize,_ ctx:CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let box = item.rect(size)
        let local = CGRect(x:-box.width/2,y:-box.height/2,width:box.width,height:box.height)
        ctx.translateBy(x:box.midX,y:box.midY)
        ctx.rotate(by:item.rotation * .pi/180)
        ctx.scaleBy(x:item.flipX ? -1 : 1,y:item.flipY ? -1 : 1)
        ctx.setAlpha(item.opacity)
        let d = min(box.width,box.height)/45
        if item.shadow { ctx.setShadow(offset:CGSize(width:d/2,height:d),blur:d*1.6,color:CGColor(gray:0,alpha:0.4)) }
        if item.outline {
            ctx.beginTransparencyLayer(auxiliaryInfo:nil)
            for i in 0..<16 {
                ctx.saveGState()
                ctx.scaleBy(x:1,y:-1)
                let a = CGFloat(i) * .pi/8
                ctx.clip(to:local.offsetBy(dx:d*cos(a),dy:d*sin(a)),mask:item.art.image)
                ctx.setFillColor(CGColor(gray:1,alpha:1))
                ctx.fill(local.insetBy(dx:-2*d,dy:-2*d))
                ctx.restoreGState()
            }
        }
        paint(item.art.image,in:local,ctx)
        if item.outline { ctx.endTransparencyLayer() }
    }
}
