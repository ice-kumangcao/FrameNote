import SwiftUI

@main
struct Icon {
    @MainActor static func main() throws {
        let artwork = ZStack {
            RoundedRectangle(cornerRadius: 182)
                .fill(LinearGradient(colors: [Color(red: 0.26, green: 0.65, blue: 1), Color(red: 0.1, green: 0.24, blue: 0.78)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            Landscape().frame(width: 530, height: 371).clipShape(RoundedRectangle(cornerRadius: 27))
                .padding(37).padding(.bottom, 48).background(.white, in: RoundedRectangle(cornerRadius: 57))
                .shadow(color: .black.opacity(0.25), radius: 28, y: 20)
                .rotationEffect(.degrees(-9))
        }.frame(width: 1024, height: 1024)
        for n in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                let renderer = ImageRenderer(content: artwork)
                renderer.scale = CGFloat(n * factor) / 1024
                let suffix = factor == 2 ? "@2x" : ""
                let url = URL(fileURLWithPath: CommandLine.arguments[1])
                    .appendingPathComponent("icon_\(n)x\(n)\(suffix).png")
                guard let image = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url)
            }
        }
    }
}
