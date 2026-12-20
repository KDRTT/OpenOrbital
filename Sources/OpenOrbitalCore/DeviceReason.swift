import Foundation

/// Why a device can't be added or used, in words (the "Add a Device…" window and the device's page). Every refusal of the
/// device check has one sentence; a new refusal needs a line here (`DeviceReasonTests`).
public enum DeviceReason {
    /// `code`: `DeviceInterfaceCheck.Refusal.code`.
    public static func text(code: String) -> String {
        switch code {
        case "keyboard", "keyboard-page": tr("settings.addDevice.reason.keyboard", "A keyboard. Open Orbital never reads what you type.")
        case "keypad", "consumer-keypad", "telephony-keypad": tr("settings.addDevice.reason.keypad", "It has a number pad. Open Orbital never reads one.")
        case "mouse", "pointer", "wheel": tr("settings.addDevice.reason.mouse", "A mouse, or it has a pointer or a wheel.")
        case "digitizer": tr("settings.addDevice.reason.touch", "It has a pen or touch surface.")
        case "security-key": tr("settings.addDevice.reason.securityKey", "A security key. Open Orbital never reads one.")
        case "unicode", "braille", "magnetic-stripe": tr("settings.addDevice.reason.text", "It sends text. Open Orbital never reads text.")
        case "apple-device": tr("settings.addDevice.reason.apple", "An Apple device. These can't be added.")
        case "transport": tr("settings.addDevice.reason.builtIn", "Not connected over USB or Bluetooth.")
        case "vendor-id-source": tr("settings.addDevice.reason.bluetoothId", "Open Orbital can't identify it over Bluetooth. Try a USB cable.")
        case "being-taught": tr("settings.addDevice.reason.beingTaught", "You are teaching it in Add a Device. It works again when that ends.")
        case "3dxware-running": tr("settings.addDevice.reason.threeDxWare", "3DxWare is running, so Open Orbital leaves this 3Dconnexion device to 3DxWare.")
        default: tr("settings.addDevice.reason.unreadable", "Open Orbital doesn't understand how it describes itself.")
        }
    }

    /// What to tell about an added device that is there and can't be used; nil when there is nothing to tell.
    public static func text(_ state: AddedDeviceState?) -> String? {
        switch state {
        case .refused(let code): text(code: code)
        case .cannotOpen: tr("settings.addDevice.cannotOpen.title", "Open Orbital can't listen to this device")
        case .listening, .notConnected, nil: nil
        }
    }
}
