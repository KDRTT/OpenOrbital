import Foundation

/// What "Add a Device…" found out about a device, and the recipe it makes of it. The recipe is only text: it goes to the
/// same validator, review sheet and approval as a file. Pure.
public struct TaughtDevice: Sendable {
    public struct Key: Hashable, Sendable, Identifiable {
        /// The recipe's key id ("key3"): given once, in the order the keys were found, never used again.
        public var id: String
        public var name: String
        public var source: KeySource
        public init(id: String, name: String, source: KeySource) { self.id = id; self.name = name; self.source = source }
    }

    public var name: String
    public var brand: String
    public var vendorID: Int
    public var productID: Int
    public var usagePage: Int
    public var usage: Int
    public var keys: [Key]
    public var cap: [CapMovement: TaughtAxis]
    /// Nil: no drawing.
    public var sketch: DeviceSketch?

    public init(name: String, brand: String, vendorID: Int, productID: Int, usagePage: Int, usage: Int, keys: [Key],
                cap: [CapMovement: TaughtAxis] = [:], sketch: DeviceSketch? = nil) {
        self.name = name; self.brand = brand; self.vendorID = vendorID; self.productID = productID
        self.usagePage = usagePage; self.usage = usage; self.keys = keys; self.cap = cap; self.sketch = sketch
    }

    /// Can the recipe say this key? A report has one byte of key codes in a recipe, so a code in another byte of the same
    /// report than the codes found before cannot be written (the window does not add it).
    public func accepts(_ source: KeySource) -> Bool {
        guard case .code(let report, let byte, _) = source else { return true }
        return !keys.contains { if case .code(report, let other, _) = $0.source { other != byte } else { false } }
    }

    /// The longest texts the recipe format takes.
    public static let nameLimit = 80, brandLimit = 40, keyNameLimit = 24
    static let drawnTextLimit = 12

    /// The recipe's id and settings key: from the device's ids, so a device that is removed and added again finds its
    /// settings. `taken`: the ones in use.
    public func identifiers(taken: Set<String>) -> (id: String, settingsKey: String) {
        let ids = String(format: "%04x-%04x", vendorID, productID)
        // Each name in use rules out at most one number, so one more than there are names always finds a free one.
        for n in 1...(taken.count + 1) {
            let end = n == 1 ? "" : "-\(n)"
            let id = "device." + ids + end, key = "device-" + ids + end
            if !taken.contains(id), !taken.contains(key) { return (id, key) }
        }
        preconditionFailure("unreachable: \(taken.count + 1) numbers for \(taken.count) names")
    }

    /// The recipe file. Nil only when nothing was taught.
    public func recipe(taken: Set<String> = []) -> (data: Data, id: String, settingsKey: String)? {
        guard !keys.isEmpty || !cap.isEmpty else { return nil }
        let (id, settingsKey) = identifiers(taken: taken)
        func hex(_ value: Int) -> String { String(format: "0x%04X", value) }
        var object: [String: Any] = [
            "format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": id, "version": "1",
            "name": RecipeText.fitted(name, limit: Self.nameLimit), "brand": RecipeText.fitted(brand, limit: Self.brandLimit),
            "settingsKey": settingsKey,
            "match": ["vendorId": hex(vendorID), "productId": hex(productID), "usagePage": hex(usagePage), "usage": hex(usage)],
        ]
        object["keys"] = keys.map { key -> [String: Any] in
            var out: [String: Any] = ["id": key.id, "label": RecipeText.fitted(key.name, limit: Self.keyNameLimit)]
            // Only a key with a bit of its own can be held while another goes down.
            if case .bit = key.source { out["canHold"] = true }
            return out
        }
        let movements = CapMovement.allCases.filter { cap[$0] != nil }
        if !movements.isEmpty { object["has"] = ["cap": ["axes": movements.map(\.axis.rawValue)]] }
        object["input"] = ["reports": reports(movements)]
        if let sketch { object["drawings"] = [drawing(sketch)] }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return (data, id, settingsKey)
    }

    private func reports(_ movements: [CapMovement]) -> [[String: Any]] {
        let ids = Set(keys.map(\.source.report) + cap.values.map(\.source.report)).sorted()
        return ids.map { report in
            var out: [String: Any] = ["id": report]
            let axes = movements.compactMap { movement -> [String: Any]? in
                guard let axis = cap[movement], axis.source.report == report else { return nil }
                var item: [String: Any] = ["axis": movement.axis.rawValue, "byte": axis.source.byte, "size": axis.source.size, "signed": axis.source.signed,
                                           "order": axis.source.big ? "big" : "little", "full": axis.full]
                if axis.invert { item["invert"] = true }
                return item
            }
            if !axes.isEmpty { out["axes"] = axes }
            var bits: [[String: Any]] = [], codes: [[String: Any]] = [], codeByte: Int?
            for key in keys where key.source.report == report {
                switch key.source {
                case .bit(_, let byte, let bit): bits.append(["key": key.id, "byte": byte, "bit": bit])
                case .code(_, let byte, let value): codeByte = byte; codes.append(["key": key.id, "code": value])
                }
            }
            if !bits.isEmpty { out["bits"] = bits }
            if let codeByte {
                out["code"] = ["byte": codeByte, "release": 0, "codes": codes]
                out["minLength"] = codeByte + 1                       // the format wants the code byte always there
            }
            return out
        }
    }

    private func drawing(_ sketch: DeviceSketch) -> [String: Any] {
        let box = [DeviceSketch.margin, DeviceSketch.margin, sketch.outlineWidth, sketch.outlineHeight]
        var details: [[String: Any]] = []
        if let cap = sketch.cap, !self.cap.isEmpty {
            let size = DeviceSketch.capSize, inset = 20
            details = [["ellipse": [cap.x, cap.y, size, size], "style": "accent"],
                       ["ellipse": [cap.x + inset, cap.y + inset, size - 2 * inset, size - 2 * inset], "style": "line"]]
        }
        let outline: [String: Any] = sketch.outline == .round ? ["ellipse": box] : ["rect": box, "radius": DeviceSketch.radius]
        var drawn: [[String: Any]] = []
        for key in keys {
            guard let place = sketch.keys[key.id] else { continue }
            let text = Self.drawnText(key.name)
            drawn.append(["key": key.id, "rect": [place.x, place.y, DeviceSketch.keyWidth, DeviceSketch.keyHeight], "radius": 5,
                          "text": text, "textSize": Self.textSize(text)])
        }
        return ["id": "top", "width": sketch.width, "height": sketch.height, "outline": outline, "details": details, "keys": drawn]
    }

    /// A key's name as it fits on the drawn key.
    public static func drawnText(_ name: String) -> String {
        let name = RecipeText.fitted(name, limit: keyNameLimit)
        return name.unicodeScalars.count <= drawnTextLimit ? name : RecipeText.fitted(name, limit: drawnTextLimit - 1) + "…"
    }
    public static func textSize(_ text: String) -> Int { max(6, min(11, (DeviceSketch.keyWidth - 6) * 10 / (6 * max(text.count, 1)))) }
}
