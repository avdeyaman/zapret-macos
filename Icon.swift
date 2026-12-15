import AppKit

// Render the same silhouette at every Finder scale.
func render(size: Int) throws -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 188, cornerHeight: 188, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(gray: 0, alpha: 0.32))
    ctx.addPath(tile)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.clip()
    func gradient(_ colors: [CGFloat], _ from: CGPoint, _ to: CGPoint) {
        let g = CGGradient(colorSpace: space, colorComponents: colors, locations: nil, count: colors.count / 4)!
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    gradient([0.06,0.27,0.27,1, 0.035,0.105,0.16,1, 0.01,0.05,0.105,1],
             CGPoint(x: 260,y: 940), CGPoint(x: 710,y: 100))
    ctx.addPath(tile)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.23))
    ctx.setLineWidth(9)
    ctx.strokePath()

    // Two folded ends and the illuminated diagonal of the Z.
    func ribbon(_ points: [(CGFloat,CGFloat)], _ colors: [CGFloat]) {
        let path = CGMutablePath()
        let vertices = points.map { CGPoint(x: $0.0, y: $0.1) }
        path.move(to: CGPoint(x: (vertices[0].x + vertices[3].x)/2, y: (vertices[0].y + vertices[3].y)/2))
        for i in vertices.indices {
            path.addArc(tangent1End: vertices[i], tangent2End: vertices[(i+1) % 4], radius: 16)
        }
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: CGColor(gray: 0, alpha: 0.32))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        gradient(colors, CGPoint(x: points[0].0, y: points[0].1), CGPoint(x: points[2].0, y: points[2].1))
        ctx.restoreGState()
    }
    ribbon([(249,627),(341,767),(775,767),(652,627)],
           [0.39,1,0.77,1, 0.04,0.86,0.59,1, 0.01,0.38,0.35,1])
    ribbon([(775,397),(683,257),(249,257),(372,397)],
           [0.09,0.96,0.88,1, 0.01,0.72,0.76,1, 0.01,0.28,0.43,1])
    ribbon([(775,767),(586,767),(249,257),(438,257)],
           [0.96,1,1,1, 0.69,1,0.92,1, 0.09,0.97,0.79,1])
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

@main struct MakeIcon {
    static func main() throws {
        func chunk(_ type: String, _ payload: Data) -> Data {
            var length = UInt32(payload.count + 8).bigEndian
            return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
        }
        let sizes = [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
                     ("ic08", 256), ("ic09", 512), ("ic10", 1024)]
        var body = Data()
        for (type, size) in sizes {
            let png = try render(size: size)
            body += chunk(type, png)
            if size == 256 { try png.write(to: URL(fileURLWithPath: "build/Icon.png")) }
        }
        try chunk("icns", body).write(to: URL(fileURLWithPath: "build/Zapret.icns"))
    }
}
