#import "TDxDirectDevice.h"
#import <IOKit/hid/IOHIDLib.h>
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <zlib.h>

// Protocol facts measured on the device (2026-10-16).
// The screen is written through USB interface 0 (vendor class, bulk OUT 0x01) with Apple's IOUSBHost framework:
// no libusb, no extra download. Keys and cap come from raw HID. Interface 1 (HID) is never opened as USB.
static const uint16_t kVendor = 0x256f, kProduct = 0xc633;
static const int kWidth = 640, kHeight = 150, kHeader = 512;

@implementation TDxDirectDevice {
  IOUSBHostInterface *_interface;
  IOUSBHostPipe *_pipe;
  IOHIDManagerRef _manager;
  BOOL _exclusive;
  IOHIDDeviceRef _hid;
  uint8_t _reportBuffer[256];
  uint8_t *_packet;
  BOOL _removedTold;
  BOOL _closed;
}

static NSError *Fail(NSString *message) {
  return [NSError errorWithDomain:@"TDxDirect" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// Every input report as it came, the report id as byte 0. What it means is the device recipe's (`InputReportReader`).
void TDxDirectDeviceOnReport(void *context, IOReturn result, void *sender, IOHIDReportType type, uint32_t reportID,
                             uint8_t *report, CFIndex length) {
  TDxDirectDevice *device = (__bridge TDxDirectDevice *)context;
  if (length > 0 && device.onReport) device.onReport([NSData dataWithBytes:report length:(NSUInteger)length]);
}

static int64_t NumberProperty(io_service_t service, CFStringRef key) {
  CFTypeRef value = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0);
  int64_t result = -1;
  if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberSInt64Type, &result);
  if (value) CFRelease(value);
  return result;
}

/// Where a USB service is plugged in: its own `locationID`, or the nearest parent's (the USB device's). -1 when unknown.
static int64_t LocationOf(io_service_t service) {
  CFTypeRef value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, CFSTR("locationID"), kCFAllocatorDefault,
                                                    kIORegistryIterateRecursively | kIORegistryIterateParents);
  int64_t result = -1;
  if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberSInt64Type, &result);
  if (value) CFRelease(value);
  return result;
}

/// The USB interface 0 service of the Enterprise (the caller releases it), or IO_OBJECT_NULL. With more than one
/// Enterprise plugged in it is always the one with the lowest location, so screen, keys, cap, LEDs and the seize all
/// go to the same device (`TDxDirectDevice chosenIndexOfLocations:`). `location` and `count` may be NULL.
/// Looks the properties up in code: a matching dictionary with these keys found nothing on this Mac.
static io_service_t FindScreenInterface(int64_t *location, NSUInteger *count) {
  io_iterator_t iterator = IO_OBJECT_NULL;
  if (location) *location = -1;
  if (count) *count = 0;
  if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &iterator) != KERN_SUCCESS)
    return IO_OBJECT_NULL;
  NSMutableArray<NSNumber *> *locations = [NSMutableArray array];
  NSMutableArray<NSNumber *> *services = [NSMutableArray array];
  io_service_t service;
  while ((service = IOIteratorNext(iterator))) {
    if (NumberProperty(service, CFSTR("idVendor")) == kVendor && NumberProperty(service, CFSTR("idProduct")) == kProduct &&
        NumberProperty(service, CFSTR("bInterfaceNumber")) == 0) {
      [locations addObject:@(LocationOf(service))];
      [services addObject:@(service)];
    } else {
      IOObjectRelease(service);
    }
  }
  IOObjectRelease(iterator);
  NSInteger chosen = [TDxDirectDevice chosenIndexOfLocations:locations];
  io_service_t found = IO_OBJECT_NULL;
  for (NSUInteger i = 0; i < services.count; i++) {
    io_service_t each = (io_service_t)services[i].unsignedIntValue;
    if ((NSInteger)i == chosen) found = each; else IOObjectRelease(each);
  }
  if (location && chosen >= 0) *location = locations[(NSUInteger)chosen].longLongValue;
  if (count) *count = services.count;
  return found;
}

/// The HID device's removal callback: the Enterprise was unplugged (or re-enumerated) while it was open.
static void TDxDirectDeviceOnRemoval(void *context, IOReturn result, void *sender) {
  [(__bridge TDxDirectDevice *)context deviceWentAway];
}

+ (uint16_t)vendorID { return kVendor; }
+ (uint16_t)productID { return kProduct; }

+ (NSInteger)chosenIndexOfLocations:(NSArray<NSNumber *> *)locations {
  NSInteger chosen = -1;
  for (NSUInteger i = 0; i < locations.count; i++) {
    if (chosen < 0) { chosen = (NSInteger)i; continue; }
    int64_t each = locations[i].longLongValue, best = locations[(NSUInteger)chosen].longLongValue;
    // A known location wins over an unknown one (-1); between known ones the lowest.
    if ((best < 0 && each >= 0) || (each >= 0 && each < best)) chosen = (NSInteger)i;
  }
  return chosen;
}

+ (NSDictionary *)hidMatchingForLocation:(int64_t)location {
  NSMutableDictionary *match = [@{@kIOHIDVendorIDKey: @(kVendor), @kIOHIDProductIDKey: @(kProduct)} mutableCopy];
  if (location > 0) match[@kIOHIDLocationIDKey] = @(location);
  return match;
}

+ (BOOL)isPresent {
  io_service_t service = FindScreenInterface(NULL, NULL);
  if (service == IO_OBJECT_NULL) return NO;
  IOObjectRelease(service);
  return YES;
}

+ (instancetype)openWithError:(NSError **)error {
  return [self openExclusive:NO error:error];
}

+ (instancetype)openExclusive:(BOOL)exclusive error:(NSError **)error {
  TDxDirectDevice *d = [[TDxDirectDevice alloc] init];
  d->_packet = malloc(kHeader + 65535);

  int64_t location = -1;
  NSUInteger enterprises = 0;
  io_service_t service = FindScreenInterface(&location, &enterprises);
  if (service == IO_OBJECT_NULL) { if (error) *error = Fail(@"SpaceMouse Enterprise not found"); [d close]; return nil; }
  // Several Enterprises and no location to tell them apart: open none (not even the screen interface), so a second one
  // is never seized.
  if (enterprises > 1 && location <= 0) {
    IOObjectRelease(service);
    if (error) *error = Fail(@"several SpaceMouse Enterprises are plugged in and cannot be told apart; unplug the others");
    [d close]; return nil;
  }
  if (enterprises > 1)
    NSLog(@"[OpenOrbital] %lu SpaceMouse Enterprises are plugged in: own mode uses the one at location 0x%llx for screen, keys, "
          @"cap and LEDs, and leaves the others alone", (unsigned long)enterprises, (unsigned long long)location);
  NSError *usbError = nil;
  // Unplugged or re-enumerated: the interface is terminated. Told once, on the main thread (`onRemoved`).
  __weak TDxDirectDevice *weakDevice = d;
  IOUSBHostInterestHandler interest = ^(IOUSBHostObject *object, uint32_t messageType, void *argument) {
    if (messageType != kIOMessageServiceIsTerminated) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakDevice deviceWentAway]; });
  };
  // No "seize" option: if 3DconnexionHelper still owns the screen we want to fail, not take it away.
  d->_interface = [[IOUSBHostInterface alloc] initWithIOService:service options:IOUSBHostObjectInitOptionsNone
                                                          queue:nil error:&usbError interestHandler:interest];
  IOObjectRelease(service);
  if (!d->_interface) {
    if (error) *error = Fail([NSString stringWithFormat:@"cannot open the screen interface (%@). Is 3DconnexionHelper still running?",
                             usbError.localizedDescription ?: @"unknown"]);
    [d close]; return nil;
  }
  d->_pipe = [d->_interface copyPipeWithAddress:0x01 error:&usbError];
  if (!d->_pipe) {
    if (error) *error = Fail([NSString stringWithFormat:@"screen endpoint not available (%@)", usbError.localizedDescription ?: @"unknown"]);
    [d close]; return nil;
  }

  d->_manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
  // Keys and cap of the same Enterprise as the screen: paired by where it is plugged in. Only that one is opened (and
  // seized), never a second Enterprise. Without a location (or none found there) only a single Enterprise is opened.
  NSDictionary *hidMatch = [self hidMatchingForLocation:location];
  IOHIDManagerSetDeviceMatching(d->_manager, (__bridge CFDictionaryRef)hidMatch);
  // Own screen mode with the navigation bridge opens it exclusively (seized), so macOS turns the cap into no
  // pointer movement; the manager must be opened that way too, or its own shared open blocks the seize.
  IOOptionBits managerOptions = exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone;
  IOReturn managerResult = IOHIDManagerOpen(d->_manager, managerOptions);
  if (exclusive && managerResult != kIOReturnSuccess) {
    NSLog(@"[OpenOrbital] exclusive HID open of the manager failed: 0x%08x; reading shared", managerResult);
    IOHIDManagerClose(d->_manager, kIOHIDOptionsTypeNone);
    IOHIDManagerOpen(d->_manager, kIOHIDOptionsTypeNone);
    exclusive = NO;
  }
  NSSet *devices = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(d->_manager);
  if (devices.count == 0 && location > 0 && enterprises == 1) {
    // One Enterprise, but its HID side gives another location: it is still the one (as before the pairing).
    NSLog(@"[OpenOrbital] no HID device at location 0x%llx; the only Enterprise is used", (unsigned long long)location);
    IOHIDManagerClose(d->_manager, managerOptions);
    IOHIDManagerSetDeviceMatching(d->_manager, (__bridge CFDictionaryRef)[self hidMatchingForLocation:-1]);
    managerResult = IOHIDManagerOpen(d->_manager, managerOptions);
    if (exclusive && managerResult != kIOReturnSuccess) {
      IOHIDManagerClose(d->_manager, kIOHIDOptionsTypeNone);
      IOHIDManagerOpen(d->_manager, kIOHIDOptionsTypeNone);
      exclusive = NO;
    }
    devices = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(d->_manager);
  }
  if (devices.count == 0) { if (error) *error = Fail(@"no HID device for keys and cap"); [d close]; return nil; }

  d->_hid = (IOHIDDeviceRef)CFRetain((__bridge CFTypeRef)devices.anyObject);
  // Exclusive (seized) only when asked: macOS then turns the cap into no pointer movement. Released in `close`.
  IOOptionBits hidOptions = exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone;
  IOReturn deviceResult = IOHIDDeviceOpen(d->_hid, hidOptions);
  d->_exclusive = exclusive && deviceResult == kIOReturnSuccess;
  if (exclusive) NSLog(@"[OpenOrbital] exclusive HID open of the device: 0x%08x", deviceResult);
  if (exclusive && !d->_exclusive) IOHIDDeviceOpen(d->_hid, kIOHIDOptionsTypeNone);   // held elsewhere: read it shared
  IOHIDDeviceRegisterInputReportCallback(d->_hid, d->_reportBuffer, sizeof d->_reportBuffer, TDxDirectDeviceOnReport, (__bridge void *)d);
  IOHIDDeviceRegisterRemovalCallback(d->_hid, TDxDirectDeviceOnRemoval, (__bridge void *)d);
  IOHIDDeviceScheduleWithRunLoop(d->_hid, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
  return d;
}

- (BOOL)isExclusive { return _exclusive; }

- (void)deviceWentAway {
  if (_removedTold || _closed) return;       // once; and never after `close`
  _removedTold = YES;
  NSLog(@"[OpenOrbital] the SpaceMouse Enterprise went away (unplugged or re-enumerated)");
  if (self.onRemoved) self.onRemoved();
}

- (BOOL)writeFrame:(NSData *)pixels error:(NSError **)error {
  if (!_pipe) { if (error) *error = Fail(@"device closed"); return NO; }
  if (pixels.length != (NSUInteger)(kWidth * kHeight * 2)) { if (error) *error = Fail(@"frame must be 640x150 pixels"); return NO; }
  memset(_packet, 0, kHeader);
  z_stream z; memset(&z, 0, sizeof z);
  if (deflateInit2(&z, -1, Z_DEFLATED, -15, 9, Z_FIXED) != Z_OK) { if (error) *error = Fail(@"deflate init failed"); return NO; }
  z.next_in = (Bytef *)pixels.bytes; z.avail_in = (uInt)pixels.length;
  z.next_out = _packet + kHeader; z.avail_out = 65535;
  int rc = deflate(&z, Z_FINISH);
  int clen = 65535 - (int)z.avail_out;
  deflateEnd(&z);
  if (rc != Z_STREAM_END) { if (error) *error = Fail(@"frame does not compress below 64 KB"); return NO; }
  _packet[0] = 0x11; _packet[1] = 0x0f; _packet[2] = clen & 0xff; _packet[3] = clen >> 8;
  _packet[12] = 0x00; _packet[13] = 0x3f; _packet[14] = 0x01; _packet[15] = 0xef;
  size_t total = kHeader + clen, off = 0;
  NSMutableData *chunk = [NSMutableData dataWithLength:64];
  while (off < total) {
    NSUInteger n = total - off > 64 ? 64 : total - off;
    chunk.length = n;
    memcpy(chunk.mutableBytes, _packet + off, n);
    NSUInteger sent = 0;
    NSError *usbError = nil;
    if (![_pipe sendIORequestWithData:chunk bytesTransferred:&sent completionTimeout:1.0 error:&usbError]) {
      if (error) *error = Fail([NSString stringWithFormat:@"screen write failed: %@", usbError.localizedDescription ?: @"unknown"]);
      // The rest of this frame is dropped and the next one starts from its header. Anything still queued on our bulk OUT
      // pipe is aborted first: a host-side operation only (the host controller drops its pending transfers; nothing is
      // sent to the device). NEEDS A HARDWARE TEST (release review S6): does the screen take the next whole frame after a
      // failed one?
      // TODO(after a test on a secondary Enterprise): `clearStallWithError:` is NOT host-side: it sends
      // CLEAR_FEATURE(ENDPOINT_HALT) to the device and resets the data toggle. It may come back only for a write that
      // failed with kUSBHostReturnPipeStalled (never after a timeout, where the endpoint is not halted), and only once it
      // was tried on a secondary Enterprise (CLAUDE.md, "Device safety").
      [_pipe abortWithOption:IOUSBHostAbortOptionSynchronous error:nil];
      return NO;
    }
    off += sent ? sent : n;
  }
  return YES;
}

- (void)setBrightness:(NSInteger)percent {
  if (!_hid) return;
  uint8_t report[2] = {0x11, (uint8_t)(percent <= 0 ? 0x00 : 0x60 + (percent > 100 ? 4 : percent * 4 / 100))};
  IOHIDDeviceSetReport(_hid, kIOHIDReportTypeFeature, 0x11, report, 2);
}

- (BOOL)setLEDMask:(uint8_t)mask {
  if (!_hid) return NO;
  uint8_t report[2] = {4, mask};
  IOReturn rc = IOHIDDeviceSetReport(_hid, kIOHIDReportTypeOutput, 4, report, 2);
  if (rc != kIOReturnSuccess && getenv("CSM_DEBUG")) NSLog(@"[TDxDirectDevice] LED SetReport failed: 0x%x", rc);
  return rc == kIOReturnSuccess;
}

- (void)close {
  if (_hid) {
    IOHIDDeviceRegisterRemovalCallback(_hid, NULL, NULL);
    IOHIDDeviceUnscheduleFromRunLoop(_hid, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    IOHIDDeviceClose(_hid, _exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone);
    CFRelease(_hid); _hid = NULL;
  }
  if (_manager) { IOHIDManagerClose(_manager, _exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone); CFRelease(_manager); _manager = NULL; }
  _pipe = nil;
  if (_interface) { [_interface destroy]; _interface = nil; }
  free(_packet); _packet = NULL;
  _closed = YES;
}

- (void)dealloc { [self close]; }

@end
