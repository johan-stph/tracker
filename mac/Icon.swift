import AppKit

@main struct MakeIcon {
  static func drawMark(in context: CGContext) {
    let tile = CGRect(x: 96, y: 96, width: 832, height: 832)
    context.setFillColor(CGColor(red: 0.075, green: 0.09, blue: 0.125, alpha: 1))
    context.addPath(CGPath(roundedRect: tile, cornerWidth: 188, cornerHeight: 188, transform: nil))
    context.fillPath()

    let white = CGColor(gray: 0.99, alpha: 1)
    let mint = CGColor(red: 0.30, green: 0.94, blue: 0.75, alpha: 1)
    context.setLineWidth(112)
    context.setLineCap(.round)
    func track(_ x: CGFloat, _ y: CGFloat, _ rise: CGFloat, _ color: CGColor) {
      context.setStrokeColor(color)
      context.move(to: CGPoint(x: x, y: y))
      context.addLine(to: CGPoint(x: x + rise / 2, y: y + rise))
      context.strokePath()
    }
    track(272, 448, 192, white)
    track(400, 288, 448, white)
    track(656, 384, 192, mint)
  }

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
      guard let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw CocoaError(.fileWriteUnknown) }
      let scale = CGFloat(size) / 1024
      context.scaleBy(x: scale, y: scale)
      drawMark(in: context)
      let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(
        using: .png, properties: [:])!
      contents.append(chunk(key, png))
    }
    try chunk("icns", contents).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
  }
}
