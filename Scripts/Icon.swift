import AppKit
import SwiftUI
@main struct Icon {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = CGFloat(size)
                let icon = Mark().padding(side * 0.096).frame(width: side, height: side)
                let renderer = ImageRenderer(content: icon)
                renderer.scale = CGFloat(scale)
                guard let cg = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { fatalError() }
                let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
                try data.write(to: URL(fileURLWithPath: ".build/AppIcon.iconset/" + name))
            }
        }
    }
}
