import Accelerate
import CoreGraphics
import Foundation

public struct PhotoTone: Equatable, Codable, Sendable {
    public var exposure: CGFloat = 0
    public var brightness: CGFloat = 0
    public var contrast: CGFloat = 0
    public var saturation: CGFloat = 0
    public var warmth: CGFloat = 0
    public var sharpness: CGFloat = 0

    public var highlights: CGFloat = 0
    public var shadows: CGFloat = 0
    public var tint: CGFloat = 0
    public var vignette: CGFloat = 0
    public var grain: CGFloat = 0

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try values.decodeIfPresent(CGFloat.self, forKey: .exposure) ?? 0
        brightness = try values.decodeIfPresent(CGFloat.self, forKey: .brightness) ?? 0
        contrast = try values.decodeIfPresent(CGFloat.self, forKey: .contrast) ?? 0
        saturation = try values.decodeIfPresent(CGFloat.self, forKey: .saturation) ?? 0
        warmth = try values.decodeIfPresent(CGFloat.self, forKey: .warmth) ?? 0
        sharpness = try values.decodeIfPresent(CGFloat.self, forKey: .sharpness) ?? 0
        highlights = try values.decodeIfPresent(CGFloat.self, forKey: .highlights) ?? 0
        shadows = try values.decodeIfPresent(CGFloat.self, forKey: .shadows) ?? 0
        tint = try values.decodeIfPresent(CGFloat.self, forKey: .tint) ?? 0
        vignette = try values.decodeIfPresent(CGFloat.self, forKey: .vignette) ?? 0
        grain = try values.decodeIfPresent(CGFloat.self, forKey: .grain) ?? 0
    }

    public init() {}

    var valid: Bool {
        (-2...2).contains(exposure) && (0...1).contains(sharpness)
            && (0...1).contains(vignette) && (0...1).contains(grain)
            && [brightness, contrast, saturation, warmth, highlights, shadows, tint].allSatisfy { (-1...1).contains($0) }
    }

    // 在同一张 sRGB 矩阵里合并曝光、对比度、色温和饱和度。每行对应输入的一个分量。
    private var matrix: [Int16] {
        let gain = pow(2, exposure / 2.2) * (1 + contrast)
        let weights: [CGFloat] = [0.2126, 0.7152, 0.0722]
        let balance: [CGFloat] = [1 + warmth * 0.30 + tint * 0.12, 1 - tint * 0.22, 1 - warmth * 0.30 + tint * 0.12]
        var result = [Int16](repeating: 0, count: 16)
        for i in 0..<3 {
            for j in 0..<3 {
                let amount = (i == j ? 1 + saturation : 0) - saturation * weights[i]
                result[4*i+j] = Int16((2048 * gain * balance[i] * amount).rounded())
            }
            result[12+i] = Int16((2048 * (brightness * 0.4 - contrast * 0.5)).rounded())
        }
        result[15] = 2048
        return result
    }

    // 只处理照片本身，避免将相框、贴纸、图注送入滤镜。
    func render(_ source: CGImage, preview: Bool) -> CGImage? {
        guard self != PhotoTone() else { return source }
        guard valid else { return nil }
        let scale = preview ? min(1, 2048 / CGFloat(max(source.width, source.height))) : 1
        let w = max(1, Int((CGFloat(source.width) * scale).rounded()))
        let h = max(1, Int((CGFloat(source.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                    CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        let flags = vImage_Flags(kvImageNoFlags)
        var pixels = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w),
                                   rowBytes: context.bytesPerRow)
        var output = pixels
        let bias = [Int32](repeating: 1024, count: 4)
        guard vImageUnpremultiplyData_RGBA8888(&pixels, &output, flags) == kvImageNoError,
              vImageMatrixMultiply_ARGB8888(&pixels, &output, matrix, 2048, nil, bias, flags) == kvImageNoError
        else { return nil }
        if sharpness > 0 && w >= 3 && h >= 3 {
            let amount = Int16((sharpness * 128).rounded())
            let kernel: [Int16] = [0, -amount, 0, -amount, 256 + 4 * amount, -amount, 0, -amount, 0]
            var detail = vImage_Buffer()
            guard vImageBuffer_Init(&detail, pixels.height, pixels.width, 32, flags) == kvImageNoError
            else { return nil }
            defer { free(detail.data) }
            // 只取锐化后的 RGB，保留原来的透明通道。
            guard vImageConvolve_ARGB8888(&pixels, &detail, nil, 0, 0, kernel, 3, 3, 256, nil,
                    vImage_Flags(kvImageEdgeExtend)) == kvImageNoError,
                  vImageSelectChannels_ARGB8888(&detail, &pixels, &output, 0b1110, flags) == kvImageNoError
            else { return nil }
        }
        finishRGB(data, width: w, height: h, stride: context.bytesPerRow)
        guard vImagePremultiplyData_RGBA8888(&pixels, &output, flags) == kvImageNoError else { return nil }
        return context.makeImage()
    }
}

public extension Placement {
    mutating func resetCrop() {
        fit = .cover
        zoom = 1
        angle = 0
        flipX = false
        flipY = false
        offset = .zero
    }
}
