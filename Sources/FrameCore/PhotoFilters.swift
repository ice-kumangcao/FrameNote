import Foundation
import CoreGraphics

public enum PhotoFilter: String, CaseIterable, Sendable {
    case original = "原色", japanese = "日系", film = "胶片", vintage = "复古", fresh = "清新", cinema = "电影", mono = "黑白", warm = "暖阳"

    public var tone: PhotoTone {
        var t = PhotoTone()
        switch self {
        case .original: break
        case .japanese:
            t.exposure = 0.25; t.contrast = -0.12; t.saturation = -0.17
            t.shadows = 0.24; t.warmth = -0.09
        case .film:
            t.contrast = 0.1; t.grain = 0.35; t.highlights = -0.3
            t.shadows = 0.15; t.warmth = 0.1; t.vignette = 0.2
        case .vintage:
            t.warmth = 0.35; t.saturation = -0.33; t.contrast = -0.12
            t.tint = 0.08; t.grain = 0.24; t.vignette = 0.38
        case .fresh:
            t.exposure = 0.12; t.saturation = 0.22; t.tint = -0.08
            t.shadows = 0.22; t.highlights = -0.12
        case .cinema:
            t.contrast = 0.24; t.saturation = -0.14; t.warmth = -0.21
            t.highlights = -0.32; t.tint = -0.1; t.vignette = 0.4
        case .mono:
            t.saturation = -1; t.contrast = 0.18; t.shadows = 0.12; t.sharpness = 0.2
        case .warm:
            t.warmth = 0.42; t.exposure = 0.11; t.tint = 0.08; t.shadows = 0.14
        }
        return t
    }

    public func thumbnail(_ source: CGImage) -> CGImage? {
        guard let image = PhotoTone.sample(source, side: 160)?.makeImage() else { return nil }
        return tone.render(image, preview: false)
    }
}

extension PhotoTone {
    static func sample(_ source: CGImage, side: Int) -> CGContext? {
        let ratio = CGFloat(side) / CGFloat(max(source.width, source.height))
        let width = max(1, Int((CGFloat(source.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(source.height) * ratio).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                 bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// 从不透明像素的亮度分布估算曝光与反差。忽略两端的少量极值。
    public static func automatic(_ source: CGImage) -> Self {
        guard let ctx = sample(source, side: 128), let raw = ctx.data else { return Self() }
        defer { withExtendedLifetime(ctx) {} }
        let bytes = raw.assumingMemoryBound(to: UInt8.self)
        var histogram = [Int](repeating: 0, count: 256)
        var sum = 0, count = 0, chroma = 0
        for i in stride(from: 0, to: ctx.height * ctx.bytesPerRow, by: 4) where bytes[i+3] > 230 {
            let r = Int(bytes[i]), g = Int(bytes[i+1]), b = Int(bytes[i+2])
            let y = (54*r + 183*g + 19*b) >> 8
            sum += y
            histogram[y] += 1
            count += 1
            chroma += max(r,g,b) - min(r,g,b)
        }
        guard count > 0 else { return Self() }
        func percentile(_ fraction: CGFloat) -> CGFloat {
            var n = 0
            for i in histogram.indices {
                n += histogram[i]
                if CGFloat(n) >= fraction * CGFloat(count) { return CGFloat(i) / 255 }
            }
            return 1
        }
        func limit(_ x: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            (100 * min(high, max(low, x))).rounded() / 100
        }
        let low = percentile(0.04), high = percentile(0.96)
        let mean = CGFloat(sum) / CGFloat(count) / 255
        var t = Self()
        t.exposure = limit(1.1 * log2(0.48 / max(0.05, mean)), -0.85, 1.2)
        t.shadows = limit((0.21 - low) * 1.8, 0, 0.36)
        t.highlights = limit((0.82 - high) * 1.7, -0.32, 0)
        t.contrast = limit((0.78 - high + low) * 0.28, -0.08, 0.15)
        t.saturation = limit((0.27 - CGFloat(chroma) / CGFloat(count) / 255) * 0.55, -0.09, 0.14)
        return t
    }

    // 同一像素位置使用固定噪声，重绘、导出和撤销时颗粒不会闪烁。
    func finishRGB(_ data: UnsafeMutableRawPointer, width: Int, height: Int, stride: Int) {
        guard shadows != 0 || highlights != 0 || vignette != 0 || grain != 0 else { return }
        let curve: [Int] = (0...255).map { value in
            let x = CGFloat(value) / 255
            let lift = shadows * (1 - x) * (1 - x)
            return Int((78 * (lift + highlights * x * x)).rounded())
        }
        let xs = (0..<width).map { x -> CGFloat in
            let u = (CGFloat(x) + 0.5) / CGFloat(width) - 0.5
            return u * u
        }
        for y in 0..<height {
            let row = data.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            let v = (CGFloat(y) + 0.5) / CGFloat(height) - 0.5
            var seed = UInt32(truncatingIfNeeded: y) &* 747796405 &+ 2891336453
            for x in 0..<width {
                let p = row.advanced(by: 4*x)
                let luma = (54 * Int(p[0]) + 183 * Int(p[1]) + 19 * Int(p[2])) >> 8
                seed = seed &* 1664525 &+ 1013904223
                let noise = Int((CGFloat(seed >> 24) - 127.5) * grain * 0.25)
                let distance = xs[x] + v*v
                let gain = 1024 - Int(3200 * vignette * distance * distance)
                for channel in 0..<3 {
                    let value = (Int(p[channel]) + curve[luma]) * gain
                    p[channel] = UInt8(clamping: ((value + 512) >> 10) + noise)
                }
            }
        }
    }
}

extension PhotoTone {
    public func workshopImage(_ source: CGImage) throws -> CGImage {
        let side = min(1280, max(source.width, source.height))
        guard let sample = Self.sample(source, side: side)?.makeImage(),
              let image = render(sample, preview: false) else { throw ExportError.memory }
        return image
    }
}
