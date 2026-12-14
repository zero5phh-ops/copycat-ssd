// Renders LogoMark to a 1024×1024 PNG for the app icon.
// Usage: tools/render_icon.sh
import AppKit
import SwiftUI

@main
struct RenderIcon {
    @MainActor
    static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
        let renderer = ImageRenderer(content: LogoMark(size: 1024))
        renderer.scale = 1
        guard let cg = renderer.cgImage else { fatalError("render failed") }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png failed") }
        try! png.write(to: URL(fileURLWithPath: out))
        print("wrote \(out)")
    }
}
