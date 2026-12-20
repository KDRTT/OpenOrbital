// DEV ONLY, read-only: listens to the SpaceMouse Enterprise's raw HID input reports and prints
// button changes (report id 3 bits) and a motion summary (report id 1). Opens the device without
// seizing it and never writes to it. Report layout per PySpaceMouse's devices.toml (MIT):
//   report 1 = motion, report 3 = buttons (byte, bit). We build our own full key map from this.
// Build: cc -O1 -o hidlisten hidlisten.m -framework IOKit -framework Foundation
//   hidlisten [seconds]
#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDLib.h>

#define VID 0x256f
static int PID = 0xc633;

static uint8_t lastButtons[64];
static int lastLen = 0;
static long motionReports = 0, otherReports = 0, buttonEvents = 0;

static void onReport(void *ctx, IOReturn result, void *sender, IOHIDReportType type,
                     uint32_t reportID, uint8_t *report, CFIndex length) {
  if (reportID == 1) { motionReports++; return; }
  if (reportID == 3) {
    // report[0] may or may not repeat the id depending on the OS; treat bytes as PySpaceMouse does
    // (byte index counts the report id as byte 0 when present).
    int n = (int)(length < 64 ? length : 64);
    for (int b = 0; b < n; b++) {
      uint8_t changed = report[b] ^ (b < lastLen ? lastButtons[b] : 0);
      for (int bit = 0; bit < 8 && changed; bit++)
        if (changed & (1 << bit)) {
          printf("button  report3 byte %d bit %d  %s\n", b, bit, (report[b] >> bit) & 1 ? "DOWN" : "up");
          buttonEvents++;
        }
    }
    memcpy(lastButtons, report, n); lastLen = n;
    fflush(stdout);
    return;
  }
  otherReports++;
  printf("other   report %u length %ld:", reportID, (long)length);
  for (CFIndex i = 0; i < length && i < 16; i++) printf(" %02x", report[i]);
  printf("\n"); fflush(stdout);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    double seconds = argc > 1 ? atof(argv[1]) : 20;
    if (getenv("HID_PID")) PID = atoi(getenv("HID_PID"));   // e.g. 50768 for the CadMouse
    IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSDictionary *match = @{@kIOHIDVendorIDKey: @(VID), @kIOHIDProductIDKey: @(PID)};
    IOHIDManagerSetDeviceMatching(m, (__bridge CFDictionaryRef)match);
    IOReturn rc = IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);   // not seizing
    printf("IOHIDManagerOpen -> 0x%x%s\n", rc, rc == kIOReturnSuccess ? "" : " (failed: Input Monitoring permission?)");
    NSSet *devs = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(m);
    printf("matching HID devices: %lu\n", (unsigned long)devs.count);
    static uint8_t buffers[4][256];
    int i = 0;
    for (id d in devs) {
      IOHIDDeviceRef dev = (__bridge IOHIDDeviceRef)d;
      IOReturn o = IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone);
      printf("device %d open -> 0x%x\n", i, o);
      if (i < 4) {
        IOHIDDeviceRegisterInputReportCallback(dev, buffers[i], 256, onReport, NULL);
        IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
      }
      i++;
    }
    printf("listening for %.0f s ...\n", seconds); fflush(stdout);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
    printf("done: %ld button events, %ld motion reports, %ld other reports\n", buttonEvents, motionReports, otherReports);
  }
  return 0;
}
