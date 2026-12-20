// DEV ONLY: guided motion-map tool for the SpaceMouse Enterprise cap (option B, 3DconnexionHelper stopped).
// The device's own screen names a movement ("Push forward", "Tilt left" ...); the tool reads HID report 1
// (six little-endian int16 axes at bytes 1..12, as in PySpaceMouse's Enterprise map) and records which axis moved
// and in which direction. Writes a JSON file at the end.
//   hidmotion [output.json]
// Build: cc -O1 -o hidmotion hidmotion.m $(pkg-config --cflags --libs libusb-1.0) -lz \
//        -framework AppKit -framework IOKit -framework Foundation
#define LCDFRAME_NO_MAIN
#include "lcdframe.m"

static volatile int axes[6]; static volatile int haveMotion = 0; static volatile double lastMotionT = 0;
static volatile int lastLen = 0; static volatile int sawOther = 0;

static void onReport(void *ctx, IOReturn r, void *sender, IOHIDReportType type, uint32_t reportID, uint8_t *rep, CFIndex len) {
  if (reportID == 1 && len >= 13) {
    for (int i = 0; i < 6; i++) axes[i] = (int16_t)(rep[1 + i * 2] | (rep[2 + i * 2] << 8));
    haveMotion = 1; lastMotionT = nowSeconds(); lastLen = (int)len;
  } else if (reportID != 3 && reportID != 28) sawOther = (int)reportID;
}

static const char *axisNames[6] = {"axis0 (bytes 1-2)", "axis1 (bytes 3-4)", "axis2 (bytes 5-6)", "axis3 (bytes 7-8)", "axis4 (bytes 9-10)", "axis5 (bytes 11-12)"};

static int show(NSString *line1, NSString *line2, int i, int n, BOOL ok) {
  static uint16_t bmp[W * H];
  NSImage *img = [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor colorWithCalibratedWhite:0.05 alpha:1] setFill]; NSRectFill(r);
    NSColor *orange = [NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.34 alpha:1];
    NSColor *green = [NSColor colorWithCalibratedRed:0.3 green:0.85 blue:0.4 alpha:1];
    [[NSString stringWithFormat:@"%d / %d", i + 1, n] drawAtPoint:NSMakePoint(540, 118)
       withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:20], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.65 alpha:1]}];
    [(ok ? @"Got it" : @"Move the cap") drawAtPoint:NSMakePoint(24, 112)
       withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:22], NSForegroundColorAttributeName: ok ? green : orange}];
    [line1 drawAtPoint:NSMakePoint(24, 44) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:48], NSForegroundColorAttributeName: NSColor.whiteColor}];
    [line2 drawAtPoint:NSMakePoint(24, 10) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:20], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.65 alpha:1]}];
    [orange setFill]; NSRectFill(NSMakeRect(0, 0, W * (i + (ok ? 1 : 0)) / (double)n, 4));
    return YES;
  }];
  toBGR565(img, bmp);
  return writeFrame(bmp) < 0;
}

static void pump(double s) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, s, false); }

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *out = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"/tmp/claude-501/motionmap.json";
    setenv("LCD_GAIN", "1.0,0.78,0.42", 0);
    NSArray *moves = @[
      @[@"PUSH FORWARD", @"push the cap away from you, hold ~1 s, let go"], @[@"PULL BACK", @"pull the cap toward you"],
      @[@"SLIDE LEFT", @"move the cap to the left"], @[@"SLIDE RIGHT", @"move the cap to the right"],
      @[@"LIFT UP", @"pull the cap up"], @[@"PRESS DOWN", @"push the cap down"],
      @[@"TILT FORWARD", @"tip the top of the cap away from you"], @[@"TILT BACK", @"tip the top toward you"],
      @[@"TILT LEFT", @"tip the top of the cap to the left"], @[@"TILT RIGHT", @"tip the top to the right"],
      @[@"TWIST CLOCKWISE", @"turn the cap clockwise (seen from above)"], @[@"TWIST COUNTER-CLOCKWISE", @"turn it the other way"]];
    int total = (int)moves.count;

    IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSDictionary *match = @{@kIOHIDVendorIDKey: @(VID), @kIOHIDProductIDKey: @(PID)};
    IOHIDManagerSetDeviceMatching(m, (__bridge CFDictionaryRef)match);
    IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);
    NSSet *devs = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(m);
    static uint8_t buf[256];
    for (id d in devs) {
      IOHIDDeviceRef dev = (__bridge IOHIDDeviceRef)d;
      IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone);
      IOHIDDeviceRegisterInputReportCallback(dev, buf, 256, onReport, NULL);
      IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    }
    if (devs.count == 0) { fprintf(stderr, "no HID device\n"); return 1; }
    if (openDevice()) return 1;
    setBrightness(100);

    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < total; i++) {
      show(moves[i][0], moves[i][1], i, total, NO);
      pump(1.2);
      long sum[6] = {0}; int peak[6] = {0}; int samples = 0; double began = 0, start = nowSeconds();
      double lastSeen = lastMotionT;
      while (nowSeconds() - start < 30) {
        pump(0.02);
        if (lastMotionT == lastSeen) { if (began && nowSeconds() - began > 1.4) break; continue; }
        lastSeen = lastMotionT;
        int big = 0; for (int a = 0; a < 6; a++) if (abs(axes[a]) > 90) big = 1;
        if (!big) { if (began && nowSeconds() - began > 1.4) break; continue; }
        if (!began) began = nowSeconds();
        if (nowSeconds() - began < 1.4) {
          for (int a = 0; a < 6; a++) { sum[a] += axes[a]; if (abs(axes[a]) > abs(peak[a])) peak[a] = axes[a]; }
          samples++;
        }
      }
      int dom = 0; for (int a = 1; a < 6; a++) if (labs(sum[a]) > labs(sum[dom])) dom = a;
      BOOL got = samples > 3;
      printf("%-24s axis %d  %s  peak %d  (samples %d, report length %d, other report seen: %d)  all-peaks [%d %d %d %d %d %d]\\n",
             [moves[i][0] UTF8String], dom, sum[dom] >= 0 ? "+" : "-", peak[dom], samples, lastLen, sawOther,
             peak[0], peak[1], peak[2], peak[3], peak[4], peak[5]);
      fflush(stdout);
      [result addObject:@{@"move": moves[i][0], @"axis": got ? @(dom) : [NSNull null], @"sign": got ? (sum[dom] >= 0 ? @"+" : @"-") : [NSNull null],
        @"peak": @(peak[dom]), @"samples": @(samples), @"skipped": @(!got)}];
      if (got) { show(moves[i][0], [NSString stringWithFormat:@"%s %s", axisNames[dom], sum[dom] >= 0 ? "+" : "-"], i, total, YES); pump(0.9); }
      else pump(0.2);
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"device": @"SpaceMouse Enterprise 256f:c633",
      @"note": @"HID report 1, six little-endian int16 at bytes 1..12 (report id = byte 0). axis = dominant axis index, sign = direction",
      @"moves": result} options:NSJSONWritingPrettyPrinted error:nil];
    [json writeToFile:out atomically:YES];
    static uint16_t fin[W * H];
    toBGR565([NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
      [[NSColor blackColor] setFill]; NSRectFill(r);
      [@"Motion map saved" drawAtPoint:NSMakePoint(40, 60) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:52], NSForegroundColorAttributeName: NSColor.whiteColor}];
      return YES; }], fin);
    writeFrame(fin);
    printf("saved %s\\n", [out UTF8String]);
    closeDevice();
  }
  return 0;
}
