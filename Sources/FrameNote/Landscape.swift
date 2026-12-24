import SwiftUI

struct Landscape: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 100, y: size.height / 70)
            c.fill(Path(CGRect(x: 0, y: 0, width: 100, height: 70)),
                   with: .linearGradient(Gradient(colors: [
                    Color(red: 0.43, green: 0.76, blue: 1),
                    Color(red: 1, green: 0.94, blue: 0.82)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: 53)))
            c.fill(Path(ellipseIn: CGRect(x: 64, y: 12, width: 18, height: 18)),
                   with: .color(Color(red: 1, green: 0.78, blue: 0.36)))
            var hills = Path()
            hills.move(to: CGPoint(x: 0, y: 46))
            hills.addCurve(to: CGPoint(x: 100, y: 48), control1: CGPoint(x: 34, y: 1), control2: CGPoint(x: 45, y: 67))
            hills.addLine(to: CGPoint(x: 100, y: 70))
            hills.addLine(to: CGPoint(x: 0, y: 70))
            c.fill(hills, with: .color(Color(red: 0.23, green: 0.68, blue: 0.72)))
            var shore = Path()
            shore.move(to: CGPoint(x: 0, y: 56))
            shore.addCurve(to: CGPoint(x: 100, y: 32), control1: CGPoint(x: 41, y: 75), control2: CGPoint(x: 60, y: 23))
            shore.addLine(to: CGPoint(x: 100, y: 70))
            shore.addLine(to: CGPoint(x: 0, y: 70))
            c.fill(shore, with: .color(Color(red: 0.12, green: 0.33, blue: 0.69)))
        }
    }
}
