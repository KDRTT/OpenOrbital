#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDLib.h>

NS_ASSUME_NONNULL_BEGIN

/// Direct access to the SpaceMouse Enterprise: screen over USB interface 0 (Apple's IOUSBHost, no libusb), keys and cap over raw HID.
/// Needs 3DconnexionHelper stopped (it holds the screen interface). Never claims interface 1, never resets the device.
@interface TDxDirectDevice : NSObject

/// The USB ids this class opens (0x256F, 0xC633). A test checks them against the core's driver table (`tdx-enterprise`).
@property(class, nonatomic, readonly) uint16_t vendorID;
@property(class, nonatomic, readonly) uint16_t productID;

/// True when the Enterprise is plugged in (USB interface 0 exists). Opens nothing.
+ (BOOL)isPresent;

/// Opens the screen interface and the HID device. Fails with a readable message when 3DconnexionHelper still runs.
+ (nullable instancetype)openWithError:(NSError **)error;

/// As `openWithError:`, and with `exclusive` the HID device (keys and cap) is opened exclusively: macOS then no
/// longer turns the cap into pointer movement and scrolling (it does as soon as nobody holds the device), and no
/// other program reads it. `close` releases it.
+ (nullable instancetype)openExclusive:(BOOL)exclusive error:(NSError **)error;

/// The HID device is held exclusively (seized). NO when it was opened shared, also when `exclusive` was asked for but
/// macOS refused it: then the cap still moves the pointer, and the navigation bridge must not run.
@property(nonatomic, readonly) BOOL isExclusive;

/// The Enterprise went away while open (unplugged or re-enumerated): told once, on the main thread, never after `close`.
@property(nonatomic, copy, nullable) void (^onRemoved)(void);
/// Tells `onRemoved` (the HID removal callback and the USB interface's termination call it). Public for tests.
- (void)deviceWentAway;

/// With several Enterprises plugged in, which one is used: the index of the lowest known location (-1 unknown counts
/// last), -1 for none. Screen, keys, cap, LEDs and the seize all use the same choice.
+ (NSInteger)chosenIndexOfLocations:(NSArray<NSNumber *> *)locations;
/// The HID matching for the Enterprise at `location` (any Enterprise when `location` <= 0).
+ (NSDictionary *)hidMatchingForLocation:(int64_t)location;

/// Every HID input report, raw, with the report id as byte 0 (on the main thread). The device recipe says what it means.
@property(nonatomic, copy, nullable) void (^onReport)(NSData *report);

/// Full redraw. `pixels` = 640*150 uint16 values (bits 0-4 red, 5-10 green, 11-15 blue).
- (BOOL)writeFrame:(NSData *)pixels error:(NSError **)error;
/// Backlight 0...100 (HID feature report 0x11).
- (void)setBrightness:(NSInteger)percent;
/// The two LEDs (blue ring = bit 0, lock key LED = bit 1), through this device's own handle, so it also works while the
/// device is held exclusively (a second handle, as `TDxLEDControl` opens, is refused then). NO when the device refused it.
- (BOOL)setLEDMask:(uint8_t)mask;
- (void)close;

@end

/// The HID callback of the class: hands every input report to `onReport` (`context`: the device). Public so a test can
/// call it with made-up reports.
void TDxDirectDeviceOnReport(void *_Nullable context, IOReturn result, void *_Nullable sender, IOHIDReportType type, uint32_t reportID,
                             uint8_t *report, CFIndex length);

NS_ASSUME_NONNULL_END
