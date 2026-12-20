#import "TDxLEDControl.h"
#import "TDxDirectDevice.h"
#import <IOKit/hid/IOHIDLib.h>

static const uint16_t kVendor = 0x256f, kProduct = 0xc633;

@implementation TDxLEDControl {
  IOHIDManagerRef _manager;
  IOHIDDeviceRef _device;
  uint8_t _buffer[256];
}

static void OnReport(void *context, IOReturn result, void *sender, IOHIDReportType type, uint32_t reportID,
                     uint8_t *report, CFIndex length) {
  TDxLEDControl *control = (__bridge TDxLEDControl *)context;
  if (reportID == 28 && length > 1 && control.onKey) control.onKey(report[1], report[1] != 0);
}

+ (uint16_t)vendorID { return kVendor; }
+ (uint16_t)productID { return kProduct; }

+ (instancetype)open {
  TDxLEDControl *c = [[TDxLEDControl alloc] init];
  c->_manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
  NSDictionary *match = @{@kIOHIDVendorIDKey: @(kVendor), @kIOHIDProductIDKey: @(kProduct)};
  IOHIDManagerSetDeviceMatching(c->_manager, (__bridge CFDictionaryRef)match);
  IOHIDManagerOpen(c->_manager, kIOHIDOptionsTypeNone);   // not seized
  NSSet *devices = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(c->_manager);
  if (devices.count == 0) { [c close]; return nil; }
  // With several Enterprises plugged in, the same one as own mode uses: the lowest location (release review S5).
  NSArray *all = devices.allObjects;
  NSMutableArray<NSNumber *> *locations = [NSMutableArray array];
  for (id each in all) {
    CFTypeRef value = IOHIDDeviceGetProperty((__bridge IOHIDDeviceRef)each, CFSTR(kIOHIDLocationIDKey));
    int64_t location = -1;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberSInt64Type, &location);
    [locations addObject:@(location)];
  }
  NSInteger chosen = [TDxDirectDevice chosenIndexOfLocations:locations];
  if (all.count > 1) NSLog(@"[OpenOrbital] %lu SpaceMouse Enterprises: the LEDs follow the one at location 0x%llx",
                           (unsigned long)all.count, (unsigned long long)locations[(NSUInteger)chosen].longLongValue);
  c->_device = (IOHIDDeviceRef)CFRetain((__bridge CFTypeRef)all[(NSUInteger)chosen]);
  IOHIDDeviceOpen(c->_device, kIOHIDOptionsTypeNone);
  IOHIDDeviceRegisterInputReportCallback(c->_device, c->_buffer, sizeof c->_buffer, OnReport, (__bridge void *)c);
  IOHIDDeviceScheduleWithRunLoop(c->_device, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
  return c;
}

- (BOOL)setMask:(uint8_t)mask {
  if (!_device) return NO;
  uint8_t report[2] = {4, mask};
  IOReturn rc = IOHIDDeviceSetReport(_device, kIOHIDReportTypeOutput, 4, report, 2);
  if (rc != kIOReturnSuccess && getenv("CSM_DEBUG")) NSLog(@"[TDxLEDControl] SetReport failed: 0x%x", rc);
  return rc == kIOReturnSuccess;
}

- (void)close {
  if (_device) {
    IOHIDDeviceUnscheduleFromRunLoop(_device, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    IOHIDDeviceClose(_device, kIOHIDOptionsTypeNone);
    CFRelease(_device); _device = NULL;
  }
  if (_manager) { IOHIDManagerClose(_manager, kIOHIDOptionsTypeNone); CFRelease(_manager); _manager = NULL; }
}

- (void)dealloc { [self close]; }

@end
