import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SlidesCore

/// Contact sheets of all themes for looking at, written only when asked: NOVRIN_TEST_OUT=folder.
@Suite struct PictureSheets {
    @Test(arguments: Theme.names) func sheet(_ name: String) throws {
        let d = Sample.full(Theme.all(CGSize(width: 960, height: 540)).first { $0.id == name }!), painter = Painter()
        let w = 640, h = 360, cols = 2, rows = (d.slides.count + 1) / 2
        let c = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (n, s) in d.slides.enumerated() {
            let i = try #require(painter.image(s, d, number: n + 1, width: w))
            #expect(i.width == w && i.height == h)
            c.draw(i, in: CGRect(x: (n % cols) * w, y: (rows - 1 - n / cols) * h, width: w, height: h))
        }
        guard let out = ProcessInfo.processInfo.environment["NOVRIN_TEST_OUT"] else { return }
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out).appendingPathComponent(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
    }
}
