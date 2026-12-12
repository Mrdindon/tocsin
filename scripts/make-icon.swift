// Dessine l'icône de l'application (cloche sur fond dégradé) : swift make-icon.swift sortie.png
// L'icône est originale : les règles de Pushover interdisent d'utiliser son logo.
import AppKit

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Fond : carré arrondi aux proportions des icônes macOS.
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: CGFloat(size) - 2 * inset, height: CGFloat(size) - 2 * inset)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.99, green: 0.62, blue: 0.20, alpha: 1),
                    NSColor(red: 0.86, green: 0.24, blue: 0.22, alpha: 1)])!.draw(in: shape, angle: -90)

// Cloche (symbole SF) en blanc.
let config = NSImage.SymbolConfiguration(pointSize: 440, weight: .semibold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
if let bell = NSImage(systemSymbolName: "bell.and.waves.left.and.right.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let s = bell.size
    bell.draw(in: NSRect(x: (CGFloat(size) - s.width) / 2, y: (CGFloat(size) - s.height) / 2, width: s.width, height: s.height))
}
NSGraphicsContext.restoreGraphicsState()

try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
