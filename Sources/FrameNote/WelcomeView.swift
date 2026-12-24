import SwiftUI

struct WorkspaceBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            let dark = scheme == .dark
            let base = dark ? Color(red: 0.115, green: 0.121, blue: 0.14) : Color(red: 0.954, green: 0.959, blue: 0.972)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            var dots = Path()
            for x in stride(from: 10.0, to: size.width, by: 20) {
                for y in stride(from: 10.0, to: size.height, by: 20) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                }
            }
            context.fill(dots, with: .color(.primary.opacity(0.12)))
        }.allowsHitTesting(false)
    }
}

struct TransparencyGrid: View {
    private static let tile = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
        NSColor.white.setFill()
        rect.fill()
        NSColor(white: 0.90, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 10, height: 10).fill()
        NSRect(x: 10, y: 10, width: 10, height: 10).fill()
        return true
    }
    var body: some View { Rectangle().fill(ImagePaint(image: Image(nsImage: Self.tile))) }
}

struct WelcomeView: View {
    let open: () -> Void
    let collage: () -> Void
    let selectFrame: (BuiltinFrame) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.51, green: 0.67, blue: 1).gradient)
                    .frame(width: 108, height: 84).rotationEffect(.degrees(-13)).offset(x: -9, y: -3)
                Landscape().frame(width: 98, height: 68).clipShape(RoundedRectangle(cornerRadius: 5))
                    .padding(7).padding(.bottom, 7).background(.white, in: RoundedRectangle(cornerRadius: 11))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 5)
                    .rotationEffect(.degrees(7)).offset(x: 7, y: 3)
            }
            .padding(.bottom, 32)
            .allowsHitTesting(false)
            Text("拖入图片开始").font(.system(size: 23, weight: .semibold)).allowsHitTesting(false)
            Text("多选 2–9 张自动拼图，也可按 ⌘V 粘贴").foregroundStyle(.secondary)
                .padding(.top, 8).padding(.bottom, 22).allowsHitTesting(false)
            HStack(spacing: 12) {
                Button(action: open) {
                    Label("打开图片", systemImage: "folder").padding(.horizontal, 10)
                }.buttonStyle(.borderedProminent).help("打开图片  ⌘O")
                Button(action: collage) {
                    Label("多图拼接", systemImage: "square.grid.2x2").padding(.horizontal, 10)
                }.buttonStyle(.bordered).help("选择 2–9 张图片拼成一张  ⇧⌘O")
            }.controlSize(.large)
            LazyVGrid(columns: [GridItem(.fixed(145)), GridItem(.fixed(145))], spacing: 10) {
                ForEach(BuiltinFrame.available,id:\.self) { frame in
                    Button { selectFrame(frame) } label: {
                        Label(frame.title,systemImage:frame.symbol)
                    }.help("选照片套用" + frame.title)
                }
            }.buttonStyle(.link).padding(.top,14)
        }
    }
}
