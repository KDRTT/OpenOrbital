import Foundation

// Stage D: may the generic reader open this HID interface for this recipe? (docs/history/DESIGN-device-recipe.md, "Ruling for stage
// D", and docs/history/PLAN-open-platform.md, "Device rules".) A recipe never reads a keyboard, keypad, mouse, pointer, wheel, pen,
// touch surface or security key, nor any Apple device. The primary usage page is not enough (a keyboard's consumer-control
// interface or a trackpad's vendor page would pass it), so the interface's whole report descriptor is read, and ANY such
// collection or field refuses it. A descriptor that cannot be read to the end refuses it too. Pure: the caller reads the
// descriptor and the primary usage from IORegistry and opens nothing before this says `allowed`.

public enum DeviceInterfaceCheck {
    /// Usage numbers from the USB HID Usage Tables (HUT 1.x).
    public enum Usages {
        /// Generic Desktop page.
        public static let genericDesktop = 0x01
        /// Generic Desktop: Pointer (CP).
        public static let pointer = 0x01
        /// Generic Desktop: Mouse (CA).
        public static let mouse = 0x02
        /// Generic Desktop: Keyboard (CA).
        public static let keyboard = 0x06
        /// Generic Desktop: Keypad (CA).
        public static let keypad = 0x07
        /// Generic Desktop: Joystick (CA). Allowed (stage D ruling: neither a keyboard nor a pointer; a 3D controller can
        /// present as one); a Pointer collection inside it is still refused.
        public static let joystick = 0x04
        /// Generic Desktop: Gamepad (CA). Allowed, as the joystick.
        public static let gamepad = 0x05
        /// Generic Desktop: Multi-axis Controller (CA), what a SpaceMouse is. Allowed.
        public static let multiAxisController = 0x08
        /// Generic Desktop: Wheel (DV).
        public static let wheel = 0x38
        /// Keyboard/Keypad page: every usage on it is a key of a keyboard.
        public static let keyboardPage = 0x07
        /// Consumer page.
        public static let consumer = 0x0C
        /// Consumer: Numeric Key Pad (NAry).
        public static let consumerNumericKeyPad = 0x02
        /// Consumer: AC Scroll Up (Sel) 0x0233, AC Scroll Down (Sel) 0x0234, AC Scroll (OSC) 0x0235, AC Pan Left (Sel)
        /// 0x0236, AC Pan Right (Sel) 0x0237, AC Pan (LC) 0x0238: a mouse's wheels and scroll keys.
        public static let consumerScroll = 0x0233...0x0238
        /// Consumer: AC Pan (LC), the horizontal wheel of a mouse.
        public static let acPan = 0x0238
        /// Telephony Device page.
        public static let telephony = 0x0B
        /// Telephony: Telephony Key Pad (CL).
        public static let telephonyKeyPad = 0x06
        /// Telephony: Phone Key 0–9 (0xB0–0xB9), Star (0xBA), Pound (0xBB), A–D (0xBC–0xBF).
        public static let phoneKeys = 0xB0...0xBF
        /// Unicode page: characters typed by their code point.
        public static let unicode = 0x10
        /// Braille Display page (it carries a Braille keyboard).
        public static let braille = 0x41
        /// Magnetic Stripe Reading (MSR) Devices page: card readers type what they read.
        public static let magneticStripe = 0x8E
        /// Digitizers page: pens, touch screens, touch pads (Digitizer 0x01, Pen 0x02, Touch Screen 0x04, Touch Pad 0x05).
        public static let digitizer = 0x0D
        /// FIDO Alliance page: security keys (U2F Authenticator Device 0x01).
        public static let fido = 0xF1D0
    }

    /// Usage pages a device recipe may never name in its `match` (`RecipeError.readsProtectedDevice`), whatever the usage:
    /// security keys, phone keypads, typed characters, Braille displays and card readers. A connected device with one of
    /// them anywhere in its descriptor is refused as well (`check`); the recipe is refused before any device is seen.
    public static let protectedPages: Set<Int> = [Usages.fido, Usages.telephony, Usages.unicode, Usages.braille, Usages.magneticStripe]

    /// Apple's USB vendor id. Every Apple device is refused, whatever its interfaces say.
    public static let appleVendorID = 0x05AC
    /// Apple's Bluetooth company id: macOS reports Apple's Bluetooth HID devices (Magic Trackpad, Keyboard, Mouse) with it.
    public static let appleBluetoothVendorID = 0x004C
    public static let appleVendorIDs: Set<Int> = [appleVendorID, appleBluetoothVendorID]

    public enum Refusal: Hashable, Sendable {
        case appleDevice
        /// The interface's vendor id is not the recipe's.
        case vendorDiffers
        case descriptorUnreadable(HIDDescriptor.ParseError)
        case keyboard
        case keypad
        /// A usage on the Keyboard/Keypad page anywhere in the descriptor.
        case keyboardPage
        case mouse
        case pointer
        case wheel
        /// A pen or touch surface (the Digitizers page).
        case digitizer
        case securityKey
        /// Consumer Numeric Key Pad.
        case consumerKeypad
        /// Telephony Key Pad or a phone key.
        case telephonyKeypad
        case unicode
        case braille
        case magneticStripe
        case usagePageDiffers
        case usageDiffers
        /// The primary usage page and usage macOS gives are no top-level collection of the descriptor.
        case primaryUsageNotDeclared
        /// Not connected over USB or Bluetooth: built into the Mac, or made by software.
        case transport
        /// The vendor id is a Bluetooth company id, or its source is unknown; a recipe names USB ids.
        case vendorIDSource

        /// A stable code for logs, the settings and tests. Never change one.
        public var code: String {
            switch self {
            case .appleDevice: "apple-device"
            case .vendorDiffers: "vendor-differs"
            case .descriptorUnreadable: "descriptor-unreadable"
            case .keyboard: "keyboard"
            case .keypad: "keypad"
            case .keyboardPage: "keyboard-page"
            case .mouse: "mouse"
            case .pointer: "pointer"
            case .wheel: "wheel"
            case .digitizer: "digitizer"
            case .securityKey: "security-key"
            case .consumerKeypad: "consumer-keypad"
            case .telephonyKeypad: "telephony-keypad"
            case .unicode: "unicode"
            case .braille: "braille"
            case .magneticStripe: "magnetic-stripe"
            case .usagePageDiffers: "usage-page-differs"
            case .usageDiffers: "usage-differs"
            case .primaryUsageNotDeclared: "primary-usage-not-declared"
            case .transport: "transport"
            case .vendorIDSource: "vendor-id-source"
            }
        }
    }

    /// Not a reason to refuse, but the recipe and the device disagree: the review and the developer tools show it.
    public enum Warning: Hashable, Sendable {
        /// The recipe reads an input report the descriptor does not declare.
        case reportNotDeclared(id: Int)
        /// The recipe needs a longer report (its minLength, or the last byte it reads + 1 when larger) than the descriptor
        /// declares, so it would be ignored or read past its end. Both count the report id as byte 0. Needing less is no
        /// disagreement: the Enterprise declares six key codes in report 28 and the recipe reads the first (measured
        /// 2026-12-16).
        case lengthDiffers(id: Int, recipe: Int, descriptor: Int)
    }

    public enum Verdict: Hashable, Sendable {
        case allowed(warnings: [Warning])
        case refused(Refusal)

        public var isAllowed: Bool { if case .allowed = self { true } else { false } }
        public var refusal: Refusal? { if case .refused(let refusal) = self { refusal } else { nil } }
    }

    /// The parts of a descriptor that refuse it, in a fixed order; nil when there are none.
    public static func forbiddenPart(of descriptor: HIDDescriptor) -> Refusal? {
        let usages = descriptor.usages + descriptor.collections.flatMap(\.usages)
        func any(_ page: Int, _ id: Int) -> Bool { usages.contains { $0.contains(.init(page: page, id: id)) } }
        func anyIn(_ page: Int, _ ids: ClosedRange<Int>) -> Bool {
            usages.contains { $0.page == page && $0.min <= ids.upperBound && ids.lowerBound <= $0.max }
        }
        /// A usage on the page, or a main item while the page is in force (a field needs no usage item to be on it).
        func anyOnPage(_ page: Int) -> Bool { usages.contains { $0.touches(page: page) } || descriptor.pages.contains(page) }
        let desktop = Usages.genericDesktop
        if any(desktop, Usages.keyboard) { return .keyboard }
        if any(desktop, Usages.keypad) { return .keypad }
        if anyOnPage(Usages.keyboardPage) { return .keyboardPage }
        if any(desktop, Usages.mouse) { return .mouse }
        if any(desktop, Usages.pointer) { return .pointer }
        if any(desktop, Usages.wheel) || anyIn(Usages.consumer, Usages.consumerScroll) { return .wheel }
        if anyOnPage(Usages.digitizer) { return .digitizer }
        if anyOnPage(Usages.fido) { return .securityKey }
        if any(Usages.consumer, Usages.consumerNumericKeyPad) { return .consumerKeypad }
        if any(Usages.telephony, Usages.telephonyKeyPad) || anyIn(Usages.telephony, Usages.phoneKeys) { return .telephonyKeypad }
        if anyOnPage(Usages.unicode) { return .unicode }
        if anyOnPage(Usages.braille) { return .braille }
        if anyOnPage(Usages.magneticStripe) { return .magneticStripe }
        return nil
    }

    /// May the reader open this interface for `recipe`?
    /// - Parameters:
    ///   - descriptor: the interface's report descriptor, as IORegistry gives it.
    ///   - primaryUsagePage, primaryUsage: IORegistry's `PrimaryUsagePage` and `PrimaryUsage` of the interface.
    ///   - vendorID: the device's vendor id.
    public static func check(descriptor bytes: [UInt8], primaryUsagePage: Int, primaryUsage: Int, vendorID: Int,
                             recipe: DeviceRecipe) -> Verdict {
        guard !appleVendorIDs.contains(vendorID), !appleVendorIDs.contains(recipe.match.vendorID) else { return .refused(.appleDevice) }
        guard vendorID == recipe.match.vendorID else { return .refused(.vendorDiffers) }
        let descriptor: HIDDescriptor
        do { descriptor = try HIDDescriptor.parse(bytes) } catch {
            return .refused(.descriptorUnreadable(error as? HIDDescriptor.ParseError ?? .empty))
        }
        if let part = forbiddenPart(of: descriptor) { return .refused(part) }
        // The primary usage macOS reports is the first top-level collection's; it must be one of the descriptor's.
        let primary = HIDDescriptor.Usage(page: primaryUsagePage, id: primaryUsage)
        guard descriptor.collections.contains(where: { $0.depth == 0 && $0.usages.contains { $0.contains(primary) } }) else {
            return .refused(.primaryUsageNotDeclared)
        }
        if let page = recipe.match.usagePage, page != primaryUsagePage { return .refused(.usagePageDiffers) }
        if let usage = recipe.match.usage, usage != primaryUsage { return .refused(.usageDiffers) }
        return .allowed(warnings: warnings(descriptor, recipe))
    }

    static func warnings(_ descriptor: HIDDescriptor, _ recipe: DeviceRecipe) -> [Warning] {
        var out: [Warning] = []
        for report in recipe.input?.reports ?? [] {
            guard let declared = descriptor.report(.input, id: report.id) else { out.append(.reportNotDeclared(id: report.id)); continue }
            let last = (report.axes.map { $0.byte + $0.size } + report.bits.map { $0.byte + 1 } + [report.code.map { $0.byte + 1 } ?? 0,
                        report.battery.map { $0.byte + 1 } ?? 0]).max() ?? 0
            let length = max(report.minLength ?? 1, last)
            if length > declared.length { out.append(.lengthDiffers(id: report.id, recipe: length, descriptor: declared.length)) }
        }
        return out
    }
}
