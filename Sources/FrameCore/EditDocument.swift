import CoreGraphics
import Foundation

/// sRGB 分量取值 0 ... 1，透明度独立于颜色。
public struct RGBA: Codable, Equatable, Sendable {
    public var red, green, blue, alpha: CGFloat

    public init(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let clear = RGBA(0, 0, 0, 0)
    public static let white = RGBA(1, 1, 1)
    public static let black = RGBA(0, 0, 0)
}

public struct Margins: Codable, Equatable, Sendable {
    public var top, bottom, left, right: Int

    public init(top: Int = 0, bottom: Int = 0, left: Int = 0, right: Int = 0) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }

    public init(all: Int) {
        self.init(top: all, bottom: all, left: all, right: all)
    }

    public var uniform: Bool { self == Margins(all: top) }
}

public struct CanvasStyle: Codable, Equatable, Sendable {
    public var studio = Studio()
    public var margins = Margins()
    public var borderWidth = 0
    public var borderColor = RGBA.black
    public var background = RGBA.clear
    public var radius = 0

    public init() {}
}

public struct EditDocument {
    public let photo: Photo
    public var style: CanvasStyle
    public var layers: [TextLayer] = []
    public var captionEdits = CaptionEdits()
    public var automaticPlace: PhotoPlace?

    public init(photo: Photo, style: CanvasStyle = CanvasStyle()) {
        self.photo = photo
        self.style = style
    }

    public var layout: CanvasLayout { CanvasLayout(pixels: photo.pixels, style: style) }
}

/// 以合成画布左上角为原点，统一用输出像素。
public struct CanvasLayout {
    public let size: CGSize
    public let image: CGRect
    public let outer: CGRect
    public let radius: CGFloat
    public let border: CGFloat

    public init(pixels: CGSize, style: CanvasStyle) {
        let m = style.margins
        if let fixed = style.studio.outputSize(for: pixels) {
            size = fixed
            border = min(CGFloat(max(0,style.borderWidth)), max(0,(min(fixed.width,fixed.height)-1)/2))
            let x = min(CGFloat(max(0,m.left)) + border, fixed.width-border-1)
            let y = min(CGFloat(max(0,m.top)) + border, fixed.height-border-1)
            image = CGRect(x:x,y:y,width:max(1,fixed.width-x-CGFloat(max(0,m.right))-border),
                           height:max(1,fixed.height-y-CGFloat(max(0,m.bottom))-border))
            outer = image.insetBy(dx:-border,dy:-border)
            radius = min(CGFloat(max(0,style.radius)),min(image.width,image.height)/2)
            return
        }
        let pixels = style.studio.placements[style.studio.primaryIndex].croppedSize(pixels)
        border = CGFloat(max(0, style.borderWidth))
        image = CGRect(x: CGFloat(max(0, m.left)) + border,
                       y: CGFloat(max(0, m.top)) + border,
                       width: pixels.width, height: pixels.height)
        outer = image.insetBy(dx: -border, dy: -border)
        size = CGSize(width: outer.maxX + CGFloat(max(0, m.right)),
                      height: outer.maxY + CGFloat(max(0, m.bottom)))
        radius = min(CGFloat(max(0, style.radius)), min(pixels.width, pixels.height) / 2)
    }
}
