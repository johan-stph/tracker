import AppKit
import SwiftUI

struct Mark: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 185, style: .continuous)
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.43, green: 0.39, blue: 0.95),
              Color(red: 0.20, green: 0.16, blue: 0.65),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .frame(width: 825, height: 825)
        .shadow(color: .black.opacity(0.24), radius: 22, y: 17)
      ForEach(0..<3) { i in
        let y = CGFloat(648 - i * 139)
        Path { p in
          p.move(to: CGPoint(x: 260, y: y))
          p.addLine(to: CGPoint(x: 512, y: y + 124))
          p.addLine(to: CGPoint(x: 764, y: y))
          if i == 2 {
            p.addLine(to: CGPoint(x: 512, y: y - 124))
            p.closeSubpath()
          }
        }.stroke(
          .white.opacity(0.58 + Double(i) * 0.21),
          style: StrokeStyle(lineWidth: 59, lineCap: .round, lineJoin: .round))
      }
    }.frame(width: 1024, height: 1024)
  }
}
@main struct MakeIcon {
  @MainActor static func main() throws {
    func chunk(_ kind: String, _ payload: Data) -> Data {
      var length = UInt32(payload.count + 8).bigEndian
      return Data(kind.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
    }
    var contents = Data()
    for (size, key) in [
      (16, "icp4"), (32, "icp5"), (64, "icp6"), (128, "ic07"), (256, "ic08"), (512, "ic09"),
      (1024, "ic10"),
    ] {
      let renderer = ImageRenderer(content: Mark())
      renderer.scale = CGFloat(size) / 1024
      let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(
        using: .png, properties: [:])!
      contents.append(chunk(key, png))
    }
    try chunk("icns", contents).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
  }
}
