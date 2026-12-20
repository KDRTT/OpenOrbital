// DEV ONLY: guided LED map. Sends the LED report (output report 4) with one value at a time, shows the value on the device screen,
// and you press a key on the device for what lit up: key 1 = ring, key 2 = lock LED, key 3 = both, key 4 = nothing.
// Needs 3DconnexionHelper and the OpenOrbital app stopped (own screen, like hidkeymap).
//   hidledmap [output.json]
// Build: cc -O1 -o hidledmap hidledmap.m $(pkg-config --cflags --libs libusb-1.0) -lz -framework AppKit -framework IOKit -framework Foundation
#define LCDFRAME_NO_MAIN
#include "lcdframe.m"

typedef struct { int code; int down; double t; } KeyEv;
static KeyEv keyEvents[256];
static volatile int nKeys = 0;

static void onReport(void *ctx, IOReturn r, void *sender, IOHIDReportType type, uint32_t reportID, uint8_t *rep, CFIndex len) {
  if (reportID == 28 && len > 1 && nKeys < 256) keyEvents[nKeys++] = (KeyEv){rep[1], rep[1] != 0, nowSeconds()};
}

static IOHIDDeviceRef gHid = NULL;

static IOReturn setLED(int value) {
  uint8_t report[2] = {4, (uint8_t)value};
  return IOHIDDeviceSetReport(gHid, kIOHIDReportTypeOutput, 4, report, 2);
}

static void pump(double s) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, s, false); }

static int show(NSString *title, NSString *sub, NSArray *choices, NSString *note) {
  static uint16_t bmp[W * H];
  NSImage *img = [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor colorWithCalibratedWhite:0.05 alpha:1] setFill]; NSRectFill(r);
    NSColor *orange = [NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.34 alpha:1];
    [title drawAtPoint:NSMakePoint(14, 112) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:24], NSForegroundColorAttributeName: orange}];
    [sub drawAtPoint:NSMakePoint(14, 84) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:17], NSForegroundColorAttributeName: NSColor.whiteColor}];
    int xs[4] = {6, 110, 214, 326};
    for (int i = 0; i < (int)choices.count && i < 4; i++) {
      NSRect tile = NSMakeRect(xs[i], 8, 100, 62);
      [[NSColor colorWithCalibratedWhite:0.2 alpha:1] setFill];
      [[NSBezierPath bezierPathWithRoundedRect:tile xRadius:8 yRadius:8] fill];
      [[NSString stringWithFormat:@"%d", i + 1] drawAtPoint:NSMakePoint(xs[i] + 8, 44) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:15], NSForegroundColorAttributeName: orange}];
      [choices[i] drawAtPoint:NSMakePoint(xs[i] + 8, 14) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.whiteColor}];
    }
    [note drawAtPoint:NSMakePoint(440, 30) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.65 alpha:1]}];
    return YES;
  }];
  toBGR565(img, bmp);
  return writeFrame(bmp) < 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *out = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"/tmp/claude-501/ledmap.json";
    setenv("LCD_GAIN", "1.0,0.78,0.42", 0);
    IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSDictionary *match = @{@kIOHIDVendorIDKey: @(VID), @kIOHIDProductIDKey: @(PID)};
    IOHIDManagerSetDeviceMatching(m, (__bridge CFDictionaryRef)match);
    IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);
    NSSet *devs = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(m);
    if (devs.count == 0) { fprintf(stderr, "no HID device\n"); return 1; }
    gHid = (IOHIDDeviceRef)CFRetain((__bridge CFTypeRef)devs.anyObject);
    IOHIDDeviceOpen(gHid, kIOHIDOptionsTypeNone);
    static uint8_t buf[256];
    IOHIDDeviceRegisterInputReportCallback(gHid, buf, 256, onReport, NULL);
    IOHIDDeviceScheduleWithRunLoop(gHid, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    if (openDevice()) return 1;
    setBrightness(100);

    int values[] = {1, 2, 4, 8, 16, 32, 64, 128, 3, 255};
    int total = (int)(sizeof values / sizeof values[0]);
    NSArray *choices = @[@"Ring", @"Lock LED", @"Both", @"Nothing"];
    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < total; i++) {
      setLED(0); pump(0.8);
      show(@"LED test", [NSString stringWithFormat:@"Step %d of %d: all LEDs off. Watch…", i + 1, total], @[], @"");
      pump(0.8);
      IOReturn rc = setLED(values[i]);
      show([NSString stringWithFormat:@"LED value %d sent", values[i]], @"What lit up? Press the key:", choices, rc == kIOReturnSuccess ? @"sent ok" : @"send failed");
      pump(0.4); nKeys = 0;
      int answer = 0; double start = nowSeconds();
      while (nowSeconds() - start < 90 && !answer) {
        pump(0.03);
        for (int k = 0; k < nKeys; k++) if (keyEvents[k].down && keyEvents[k].code >= 13 && keyEvents[k].code <= 16) { answer = keyEvents[k].code - 12; break; }
      }
      NSString *name = answer ? choices[answer - 1] : @"no answer";
      printf("value %3d -> %s\n", values[i], [name UTF8String]); fflush(stdout);
      [result addObject:@{@"value": @(values[i]), @"lit": name}];
      show(@"Got it", [NSString stringWithFormat:@"value %d: %@", values[i], name], @[], @"");
      pump(0.9);
    }
    setLED(1);
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"report": @"output 4", @"results": result} options:NSJSONWritingPrettyPrinted error:nil];
    [json writeToFile:out atomically:YES];
    show(@"LED test done", @"LEDs back on. Thank you!", @[], @"");
    pump(1.5);
    printf("saved %s\n", [out UTF8String]);
    closeDevice();
  }
  return 0;
}
