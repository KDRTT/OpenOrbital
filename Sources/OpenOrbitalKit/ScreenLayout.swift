import CoreGraphics

/// The 640×150 screen sits above the 12 keys, which are two blocks of 3×2:
/// left block keys 1 2 3 / 7 8 9, right block keys 4 5 6 / 10 11 12.
public enum ScreenLayout {
    public static let width = 640
    public static let height = 150

    /// Rectangle of the cell above `key` (1...12), in pixels with the origin at the top left.
    public static func cell(forKey key: Int) -> CGRect? {
        guard (1...12).contains(key) else { return nil }
        let left = [1, 2, 3, 7, 8, 9].contains(key)
        let bottom = key >= 7 && key <= 9 || key >= 10
        let column: Int
        switch key {
        case 1, 2, 3: column = key - 1
        case 7, 8, 9: column = key - 7
        case 4, 5, 6: column = key - 4
        default: column = key - 10
        }
        let cellWidth = 100.0, gap = 4.0, blockWidth = 3 * cellWidth + 2 * gap
        let originX = left ? 6.0 : Double(width) - 6.0 - blockWidth
        return CGRect(x: originX + Double(column) * (cellWidth + gap),
                      y: bottom ? 78 : 4, width: cellWidth, height: 68)
    }
}
