// DEV ONLY: guided key-map tool for the SpaceMouse Enterprise (option B, 3DconnexionHelper stopped).
// The device's own screen says which key to press; the press is read from raw HID (report 28 key code
// and report 3 button bits); then the screen shows the next key. Writes a JSON map at the end.
//   hidkeymap [output.json] ["KEY 1,KEY 2"]   (optional: only these keys)
// Build: cc -O1 -o hidkeymap hidkeymap.m $(pkg-config --cflags --libs libusb-1.0) -lz \
//        -framework AppKit -framework IOKit -framework Foundation
#define LCDFRAME_NO_MAIN
#include "lcdframe.m"

typedef struct { int isCode; int a; int b; int down; double t; } Ev;   // code: a = key code; bit: a = byte, b = bit
static Ev events[512];
static volatile int nEvents = 0;
static uint8_t lastBtn[64]; static int lastBtnLen = 0;

static void onReport(void *ctx, IOReturn r, void *sender, IOHIDReportType type, uint32_t reportID, uint8_t *rep, CFIndex len) {
  if (reportID == 28 && len > 1) {
    if (nEvents < 512) events[nEvents++] = (Ev){1, rep[1], 0, rep[1] != 0, nowSeconds()};
  } else if (reportID == 3) {
    int n = (int)(len < 64 ? len : 64);
    for (int b = 0; b < n; b++) {
      uint8_t ch = rep[b] ^ (b < lastBtnLen ? lastBtn[b] : 0);
      for (int bit = 0; bit < 8; bit++)
        if ((ch >> bit) & 1 && nEvents < 512) events[nEvents++] = (Ev){0, b, bit, (rep[b] >> bit) & 1, nowSeconds()};
    }
    memcpy(lastBtn, rep, n); lastBtnLen = n;
  }
}

static NSImage *prompt(NSString *name, int index, int total, NSString *note, BOOL ok) {
  return [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor colorWithCalibratedWhite:0.05 alpha:1] setFill]; NSRectFill(r);
    NSColor *orange = [NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.34 alpha:1];
    NSColor *green = [NSColor colorWithCalibratedRed:0.3 green:0.85 blue:0.4 alpha:1];
    [[NSString stringWithFormat:@"%d / %d", index + 1, total] drawAtPoint:NSMakePoint(540, 118)
       withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:20], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.65 alpha:1]}];
    [(ok ? @"Got it" : @"Press this key") drawAtPoint:NSMakePoint(24, 112)
       withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:22], NSForegroundColorAttributeName: ok ? green : orange}];
    [name drawAtPoint:NSMakePoint(24, 30) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:62], NSForegroundColorAttributeName: NSColor.whiteColor}];
    [note drawAtPoint:NSMakePoint(24, 6) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:16], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.6 alpha:1]}];
    NSRect bar = NSMakeRect(0, 0, W * (index + (ok ? 1 : 0)) / (double)total, 4);
    [orange setFill]; NSRectFill(bar);
    return YES;
  }];
}

static int show(NSString *name, int i, int n, NSString *note, BOOL ok) {
  static uint16_t bmp[W * H];
  toBGR565(prompt(name, i, n, note, ok), bmp);
  return writeFrame(bmp) < 0;
}

static void pump(double seconds) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false); }

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *out = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"/tmp/claude-501/keymap.json";
    setenv("LCD_GAIN", "1.0,0.78,0.42", 0);
    NSArray *names = @[@"KEY 1", @"KEY 2", @"KEY 3", @"KEY 4", @"KEY 5", @"KEY 6", @"KEY 7", @"KEY 8", @"KEY 9",
      @"KEY 10", @"KEY 11", @"KEY 12", @"ESC", @"ENTER", @"DELETE", @"TAB", @"SHIFT", @"CTRL", @"ALT", @"SPACE",
      @"V1", @"V2", @"V3", @"ROLL (rotate icon)", @"T / B", @"F / BK", @"R / L", @"ISO1 / ISO2", @"LOCK (centre)", @"MENU", @"FIT"];
    if (argc > 2) {   // optional subset, e.g. "KEY 1,KEY 2"
      NSArray *only = [[NSString stringWithUTF8String:argv[2]] componentsSeparatedByString:@","];
      names = [names filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id n, NSDictionary *b) { return [only containsObject:n]; }]];
    }
    int total = (int)names.count;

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
      show(names[i], i, total, @"(waits 30 s, then skips)", NO);
      pump(1.0); nEvents = 0;   // ignore anything before the prompt is up
      NSMutableSet *codes = [NSMutableSet set], *bits = [NSMutableSet set];
      double start = nowSeconds(), firstDown = 0;
      while (nowSeconds() - start < 30) {
        pump(0.03);
        for (int k = 0; k < nEvents; k++) {
          if (!events[k].down) continue;
          if (!firstDown) firstDown = events[k].t;
        }
        if (firstDown && nowSeconds() - firstDown > 0.45) break;      // collect the whole press
      }
      for (int k = 0; k < nEvents; k++) {
        if (!events[k].down) continue;
        if (events[k].isCode) [codes addObject:@(events[k].a)];
        else [bits addObject:[NSString stringWithFormat:@"%d.%d", events[k].a, events[k].b]];
      }
      NSArray *c = [[codes allObjects] sortedArrayUsingSelector:@selector(compare:)];
      NSArray *bt = [[bits allObjects] sortedArrayUsingSelector:@selector(compare:)];
      BOOL got = firstDown != 0;
      printf("%-20s codes=%s bits=%s%s\n", [names[i] UTF8String], [[c description] UTF8String], [[bt description] UTF8String], got ? "" : "  (skipped)");
      fflush(stdout);
      [result addObject:@{@"key": names[i], @"codes": c, @"bits": bt, @"skipped": @(!got)}];
      if (got) {
        NSString *note = c.count ? [NSString stringWithFormat:@"code %@", c.firstObject] : @"button bits only";
        show(names[i], i, total, note, YES);
        pump(0.7);
        // wait until released: no new down events for a moment
        nEvents = 0; pump(0.25);
      }
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"device": @"SpaceMouse Enterprise 256f:c633",
        @"note": @"codes = HID report 28 byte 1; bits = report 3 byte.bit (report id counts as byte 0)", @"keys": result}
        options:NSJSONWritingPrettyPrinted error:nil];
    [json writeToFile:out atomically:YES];
    static uint16_t finalFrame[W * H];
    toBGR565([NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
      [[NSColor blackColor] setFill]; NSRectFill(r);
      [@"Key map saved" drawAtPoint:NSMakePoint(40, 60) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:56], NSForegroundColorAttributeName: NSColor.whiteColor}];
      return YES; }], finalFrame);
    writeFrame(finalFrame);
    printf("saved %s\n", [out UTF8String]);
    closeDevice();
  }
  return 0;
}
