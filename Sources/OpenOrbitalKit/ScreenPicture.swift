import AppKit
import OpenOrbitalCore

/// A screen as a picture for the settings (the review sheet's "Now" and "Proposed", docs/history/DESIGN-stage-B.md 11.1): drawn
/// by the device's own renderer, at the device's 640 × 150 pixels, without the screen's colour correction.
public enum ScreenPicture {
    public static func image(layout: Layout, app: String?) -> NSImage {
        var state = ScreenState()
        state.layout = layout
        state.frontApp = app
        state.unavailable = RecipeRegistry.current.unavailableModules
        return image(state: state)
    }

    /// Any state of the screen as a picture, at the device's pixels.
    public static func image(state: ScreenState) -> NSImage {
        let rep = bitmap(state: state)
        let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        image.addRepresentation(rep)
        return image
    }

    public static func bitmap(state: ScreenState) -> NSBitmapImageRep {
        let pixels = ScreenRenderer.render(state, correction: ColorCorrection(red: 1, green: 1, blue: 1))
        let width = ScreenLayout.width, height = ScreenLayout.height
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
        let data = rep.bitmapData!
        for (index, pixel) in pixels.enumerated() {
            let r = Int(pixel & 0x1F), g = Int((pixel >> 5) & 0x3F), b = Int(pixel >> 11)
            data[index * 4] = UInt8(r * 255 / 31); data[index * 4 + 1] = UInt8(g * 255 / 63)
            data[index * 4 + 2] = UInt8(b * 255 / 31); data[index * 4 + 3] = 255
        }
        return rep
    }

    /// The current and the proposed screen of a layout file (the app: its screen now, from the stored layouts).
    public static func pictures(proposed file: LayoutFile, current: Layout?) -> (now: NSImage, proposed: NSImage) {
        let proposed = Layout(id: "proposed", name: file.name, device: file.device, app: file.app, blocks: file.blocks, keys: file.keys)
        let now = current ?? Layout(id: "now", name: "", device: file.device)
        return (image(layout: now, app: file.app), image(layout: proposed, app: file.app))
    }
}
