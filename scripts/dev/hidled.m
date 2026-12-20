// DEV ONLY: sends one HID report to the SpaceMouse Enterprise to find out how the blue LED ring is controlled.
// PySpaceMouse's devices.toml lists the Enterprise LED as output report 4 with value 1 = on ("has to be tested").
//   hidled out 4 0,1,0,1 1500      output report id 4, values in turn, 1500 ms apart
//   hidled feature 17 100,0,100 1000   feature report (that is how the screen backlight is set: id 0x11)
// Build: cc -O1 -o hidled hidled.m -framework IOKit -framework Foundation
#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDLib.h>

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 5) { fprintf(stderr, "usage: hidled out|feature <reportID> <v1,v2,...> <delay ms>\\n"); return 2; }
    IOHIDReportType type = !strcmp(argv[1], "feature") ? kIOHIDReportTypeFeature : kIOHIDReportTypeOutput;
    int reportID = atoi(argv[2]);
    NSArray *values = [[NSString stringWithUTF8String:argv[3]] componentsSeparatedByString:@","];
    double delay = atof(argv[4]) / 1000.0;
    IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSDictionary *match = @{@kIOHIDVendorIDKey: @(0x256f), @kIOHIDProductIDKey: @(0xc633)};
    IOHIDManagerSetDeviceMatching(m, (__bridge CFDictionaryRef)match);
    IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);
    NSSet *devs = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(m);
    if (devs.count == 0) { fprintf(stderr, "no device\\n"); return 1; }
    IOHIDDeviceRef dev = (__bridge IOHIDDeviceRef)devs.anyObject;
    IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone);
    for (NSString *v in values) {
      uint8_t report[2] = {(uint8_t)reportID, (uint8_t)atoi(v.UTF8String)};
      IOReturn rc = IOHIDDeviceSetReport(dev, type, reportID, report, 2);
      printf("%s report %d value %d -> 0x%x%s\\n", type == kIOHIDReportTypeFeature ? "feature" : "output", reportID, report[1], rc,
             rc == kIOReturnSuccess ? " (accepted)" : "");
      fflush(stdout);
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, delay, false);
    }
    IOHIDDeviceClose(dev, kIOHIDOptionsTypeNone);
  }
  return 0;
}
