#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The two LEDs of the SpaceMouse Enterprise (blue ring = bit 0, lock key LED = bit 1) and the lock key.
/// Works next to 3DxWare: the HID device is opened without seizing it. Output report 4 carries the mask
/// (measured 2026-10-17). Also reports key presses so the app can react to the lock key (key code 27).
@interface TDxLEDControl : NSObject

/// The USB ids this class opens (0x256F, 0xC633). A test checks them against the core's driver table (`tdx-enterprise`).
@property(class, nonatomic, readonly) uint16_t vendorID;
@property(class, nonatomic, readonly) uint16_t productID;

/// nil when the Enterprise is not connected.
+ (nullable instancetype)open;

/// HID report 28: key code, down or up.
@property(nonatomic, copy, nullable) void (^onKey)(NSInteger code, BOOL down);

/// Sends the LED mask. NO when the device did not accept it (for example it was unplugged).
- (BOOL)setMask:(uint8_t)mask;
- (void)close;

@end

NS_ASSUME_NONNULL_END
