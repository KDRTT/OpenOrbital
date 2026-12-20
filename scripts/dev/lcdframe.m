// DEV ONLY experiment (option B): draw a whole 640x150 frame on the SpaceMouse Enterprise screen.
// Needs 3DconnexionHelper stopped (it holds the screen interface). Protocol facts come from this
// project's own observation of the device (docs/enterprise-*.json); this is our own code.
//   lcdframe dash <percent>   full-screen dashboard (title, usage gauge, status line)
//   lcdframe anim [seconds]   animation test: sweeping gauge + travelling highlight, prints fps
//   lcdframe animp [seconds]  partial-update animation (only the moving band is sent)
//   lcdframe scroll           built-in transition effects (scroll left/right/down/up)
//   lcdframe bars             colour test bars (red, green, blue, white, grey, orange)
//   lcdframe bright <0-100>   backlight via HID feature report (interface 1 stays with Apple's driver)
//   lcdframe png <file.png>   full-screen from an image file (scaled to 640x150)
// Build: cc -O1 -o lcdframe lcdframe.m $(pkg-config --cflags --libs libusb-1.0) -lz \
//        -framework AppKit -framework IOKit -framework CoreFoundation
#import <AppKit/AppKit.h>
#import <IOKit/hid/IOHIDLib.h>
#include <libusb.h>
#include <zlib.h>
#include <time.h>
#include <math.h>
#include <unistd.h>

#define VID 0x256f
#define PID 0xc633
#define W 640
#define H 150
#define HDR 512

static int deflate_raw(const uint8_t *src, size_t n, uint8_t *dst, size_t cap) {
  z_stream z; memset(&z, 0, sizeof z);
  if (deflateInit2(&z, -1, Z_DEFLATED, -15, 9, Z_FIXED) != Z_OK) return -1;
  z.next_in = (Bytef *)src; z.avail_in = (uInt)n; z.next_out = dst; z.avail_out = (uInt)cap;
  int r = deflate(&z, Z_FINISH); int out = (int)(cap - z.avail_out); deflateEnd(&z);
  return r == Z_STREAM_END ? out : -1;
}

static NSImage *dashboard(int percent) {
  return [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor colorWithCalibratedWhite:0.06 alpha:1] setFill]; NSRectFill(r);
    NSColor *orange = [NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.34 alpha:1];
    NSColor *accent = percent >= 90 ? [NSColor colorWithCalibratedRed:0.9 green:0.25 blue:0.22 alpha:1] : orange;
    NSDictionary *title = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:26], NSForegroundColorAttributeName: orange};
    NSDictionary *big = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:64], NSForegroundColorAttributeName: NSColor.whiteColor};
    NSDictionary *small = @{NSFontAttributeName: [NSFont systemFontOfSize:20], NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.7 alpha:1]};
    [@"Claude" drawAtPoint:NSMakePoint(24, 100) withAttributes:title];
    [[NSString stringWithFormat:@"%d%%", percent] drawAtPoint:NSMakePoint(24, 24) withAttributes:big];
    [@"plan usage (test data)" drawAtPoint:NSMakePoint(200, 70) withAttributes:small];
    [@"Option B: we own the screen" drawAtPoint:NSMakePoint(200, 40) withAttributes:small];
    NSRect bar = NSMakeRect(200, 18, 410, 14);
    [[NSColor colorWithCalibratedWhite:0.22 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:7 yRadius:7] fill];
    NSRect fill = bar; fill.size.width = MAX(14, bar.size.width * percent / 100.0);
    [accent setFill]; [[NSBezierPath bezierPathWithRoundedRect:fill xRadius:7 yRadius:7] fill];
    return YES;
  }];
}

// Colour calibration: six labelled bars (pure red, green, blue, white, mid grey, orange).
static NSImage *bars(void) {
  return [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor blackColor] setFill]; NSRectFill(r);
    NSColor *colours[] = {
      [NSColor colorWithCalibratedRed:1 green:0 blue:0 alpha:1], [NSColor colorWithCalibratedRed:0 green:1 blue:0 alpha:1],
      [NSColor colorWithCalibratedRed:0 green:0 blue:1 alpha:1], [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1],
      [NSColor colorWithCalibratedWhite:0.5 alpha:1], [NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.34 alpha:1]};
    NSArray *names = @[@"RED", @"GREEN", @"BLUE", @"WHITE", @"GREY", @"ORANGE"];
    for (int i = 0; i < 6; i++) {
      [colours[i] setFill]; NSRectFill(NSMakeRect(i * 106 + 2, 40, 102, 100));
      [names[i] drawAtPoint:NSMakePoint(i * 106 + 12, 10) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:16], NSForegroundColorAttributeName: NSColor.whiteColor}];
    }
    return YES;
  }];
}

// Channel ramps: rows of red, green, blue and grey, each 0 -> 255 left to right.
static NSImage *ramps(void) {
  return [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[NSColor blackColor] setFill]; NSRectFill(r);
    for (int row = 0; row < 4; row++) {
      for (int x = 0; x < W; x++) {
        CGFloat v = x / (CGFloat)(W - 1);
        NSColor *c = row == 0 ? [NSColor colorWithCalibratedRed:v green:0 blue:0 alpha:1]
                   : row == 1 ? [NSColor colorWithCalibratedRed:0 green:v blue:0 alpha:1]
                   : row == 2 ? [NSColor colorWithCalibratedRed:0 green:0 blue:v alpha:1]
                              : [NSColor colorWithCalibratedRed:v green:v blue:v alpha:1];
        [c setFill]; NSRectFill(NSMakeRect(x, 112 - row * 37, 1, 34));
      }
    }
    return YES;
  }];
}

static void toBGR565(NSImage *image, uint16_t *out) {
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:W pixelsHigh:H
      bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
      bytesPerRow:W * 4 bitsPerPixel:32];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
  [image drawInRect:NSMakeRect(0, 0, W, H) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
  [NSGraphicsContext restoreGraphicsState];
  const uint8_t *p = rep.bitmapData;
  // Optional per-channel gain for colour correction: LCD_GAIN="1.0,0.85,0.6" (r,g,b)
  double gr = 1, gg = 1, gb = 1;
  const char *gain = getenv("LCD_GAIN");
  if (gain) sscanf(gain, "%lf,%lf,%lf", &gr, &gg, &gb);
  for (int i = 0; i < W * H; i++) {
    int ri = (int)(p[i * 4] * gr), gi = (int)(p[i * 4 + 1] * gg), bi = (int)(p[i * 4 + 2] * gb);
    uint8_t r = ri > 255 ? 255 : ri, g = gi > 255 ? 255 : gi, b = bi > 255 ? 255 : bi;
    uint16_t v = (uint16_t)(((b >> 3) << 11) | ((g >> 2) << 5) | (r >> 3));
    out[i] = v ? v : 0x0001;  // zero would be "transparent" in partial mode; keep real black non-zero
  }
}

static libusb_context *gCtx = NULL;
static libusb_device_handle *gHandle = NULL;

static int openDevice(void) {
  if (libusb_init(&gCtx) < 0) return 1;
  gHandle = libusb_open_device_with_vid_pid(gCtx, VID, PID);
  if (!gHandle) { fprintf(stderr, "device not found\n"); return 1; }
  int r = libusb_claim_interface(gHandle, 0);
  if (r < 0) { fprintf(stderr, "claim interface 0 failed: %s (is 3DconnexionHelper still running?)\n", libusb_error_name(r)); return 1; }
  return 0;
}

static void closeDevice(void) {
  if (gHandle) { libusb_release_interface(gHandle, 0); libusb_close(gHandle); }
  if (gCtx) libusb_exit(gCtx);
  gHandle = NULL; gCtx = NULL;
}

// Sends one full frame on the already open device. Returns bytes sent, or -1 on error.
static long writeFrameEffect(const uint16_t *bmp, uint8_t effect) {
  static uint8_t pkt[HDR + 65535];
  memset(pkt, 0, HDR);
  int clen = deflate_raw((const uint8_t *)bmp, W * H * 2, pkt + HDR, 65535);
  if (clen < 0 || clen > 65535) { fprintf(stderr, "compress failed or too big (%d)\n", clen); return 1; }
  pkt[0] = effect; pkt[1] = 0x0f; pkt[2] = clen & 0xff; pkt[3] = clen >> 8;
  if (effect == 0x18) { pkt[12] = 0x00; pkt[13] = 0x00; pkt[14] = 0x00; pkt[15] = 0x0f; }  // partial / alpha blend
  else                { pkt[12] = 0x00; pkt[13] = 0x3f; pkt[14] = 0x01; pkt[15] = 0xef; }
  size_t total = HDR + clen, off = 0;
  while (off < total) {
    int chunk = total - off > 64 ? 64 : (int)(total - off), sent = 0;
    int r = libusb_bulk_transfer(gHandle, 0x01, pkt + off, chunk, &sent, 1000);
    if (r < 0) { fprintf(stderr, "bulk write failed at %zu: %s\n", off, libusb_error_name(r)); return -1; }
    off += sent;
  }
  return (long)total;
}

static long writeFrame(const uint16_t *bmp) { return writeFrameEffect(bmp, 0x11); }

static double nowSeconds(void) {
  struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

static int sendFrame(const uint16_t *bmp) {
  if (openDevice()) return 1;
  long n = writeFrame(bmp);
  printf("sent %ld bytes\n", n);
  closeDevice();
  return n < 0;
}

// Animation test: a gauge sweeping 0 -> 100 -> 0 plus a travelling highlight. Prints the frame rate.
static int animate(double seconds) {
  if (openDevice()) return 1;
  static uint16_t bmp[W * H];
  struct timespec t0, t;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  int frames = 0; long bytes = 0; double renderT = 0, sendT = 0, worst = 0;
  for (;;) {
    clock_gettime(CLOCK_MONOTONIC, &t);
    double el = (t.tv_sec - t0.tv_sec) + (t.tv_nsec - t0.tv_nsec) / 1e9;
    if (el >= seconds) break;
    double phase = fmod(el / 4.0, 1.0);                 // 4 s per sweep
    int pct = (int)(100.0 * (phase < 0.5 ? phase * 2 : 2 - phase * 2));
    double hx = fmod(el * 320.0, W + 120) - 60;         // highlight travelling left to right
    NSImage *img = [NSImage imageWithSize:NSMakeSize(W, H) flipped:NO drawingHandler:^BOOL(NSRect r) {
      NSImage *base = dashboard(pct);
      [base drawInRect:r];
      [[NSColor colorWithCalibratedWhite:1 alpha:0.18] setFill];
      NSRectFill(NSMakeRect(hx, 0, 60, H));
      return YES;
    }];
    double a = nowSeconds();
    toBGR565(img, bmp);
    double b = nowSeconds();
    long n = writeFrame(bmp);
    double c = nowSeconds();
    if (n < 0) break;
    renderT += b - a; sendT += c - b; if (c - b > worst) worst = c - b;
    bytes += n; frames++;
  }
  printf("%d frames in %.1f s = %.1f fps, %.1f KB/frame\n", frames, seconds, frames / seconds, bytes / 1024.0 / (frames ? frames : 1));
  printf("avg render+compress-less convert %.1f ms, avg compress+USB %.1f ms, worst USB frame %.0f ms\n",
         1000 * renderT / frames, 1000 * sendT / frames, 1000 * worst);
  closeDevice();
  return 0;
}

// Partial-update animation: one full frame, then only the moving band is sent (zero = transparent).
static int animatePartial(double seconds) {
  if (openDevice()) return 1;
  static uint16_t full[W * H], part[W * H];
  toBGR565(dashboard(63), full);
  if (writeFrame(full) < 0) { closeDevice(); return 1; }
  double t0 = nowSeconds(); int frames = 0; long bytes = 0; double worst = 0; int prevX = -1;
  const int band = 60;
  for (;;) {
    double el = nowSeconds() - t0;
    if (el >= seconds) break;
    int x = (int)fmod(el * 320.0, W - band);
    memset(part, 0, sizeof part);
    int x0 = prevX < 0 ? x : (prevX < x ? prevX : x), x1 = (prevX < 0 ? x : (prevX > x ? prevX : x)) + band;
    for (int j = 0; j < H; j++)
      for (int i = x0; i < x1 && i < W; i++) {
        uint16_t v = full[j * W + i];                      // original pixel (erases the old band)
        if (i >= x && i < x + band) v = (uint16_t)(((v >> 1) & 0x7BEF) + 0x39E7);  // brighten inside the new band
        part[j * W + i] = v ? v : 1;
      }
    double a = nowSeconds();
    long n = writeFrameEffect(part, 0x18);
    double b = nowSeconds();
    if (n < 0) break;
    if (b - a > worst) worst = b - a;
    bytes += n; frames++; prevX = x;
  }
  printf("partial: %d frames in %.1f s = %.1f fps, %.1f KB/frame, worst %.0f ms\n", frames, seconds, frames / seconds,
         bytes / 1024.0 / (frames ? frames : 1), 1000 * worst);
  closeDevice();
  return 0;
}

// Built-in effects: send the dashboard, then the colour bars, once with each effect byte.
static int scrollTest(void) {
  if (openDevice()) return 1;
  static uint16_t a[W * H], b[W * H];
  toBGR565(dashboard(63), a); toBGR565(bars(), b);
  uint8_t effects[] = {0x16, 0x17, 0x14, 0x15};
  const char *names[] = {"scroll left (0x16)", "scroll right (0x17)", "scroll down (0x14)", "scroll up (0x15)"};
  writeFrame(a); sleep(2);
  for (int i = 0; i < 4; i++) {
    printf("now: %s\n", names[i]); fflush(stdout);
    writeFrameEffect(i % 2 == 0 ? b : a, effects[i]);
    sleep(3);
  }
  closeDevice();
  return 0;
}

static int setBrightness(int percent) {
  IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
  NSDictionary *match = @{@kIOHIDVendorIDKey: @(VID), @kIOHIDProductIDKey: @(PID)};
  IOHIDManagerSetDeviceMatching(m, (__bridge CFDictionaryRef)match);
  IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);
  NSSet *devs = (__bridge_transfer NSSet *)IOHIDManagerCopyDevices(m);
  int result = 1;
  for (id d in devs) {
    IOHIDDeviceRef dev = (__bridge IOHIDDeviceRef)d;
    uint8_t report[2] = {0x11, (uint8_t)(percent <= 0 ? 0x00 : 0x60 + (percent > 100 ? 4 : percent * 4 / 100))};
    IOReturn rc = IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x11, report, 2);
    printf("feature report 0x11 = 0x%02x -> 0x%x\n", report[1], rc);
    if (rc == kIOReturnSuccess) result = 0;
  }
  if (devs.count == 0) fprintf(stderr, "no HID device found\n");
  return result;
}

#ifndef LCDFRAME_NO_MAIN
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: lcdframe dash <percent> | bright <0-100> | png <file>\n"); return 2; }
    if (!strcmp(argv[1], "bright")) return setBrightness(argc > 2 ? atoi(argv[2]) : 100);
    if (!strcmp(argv[1], "anim")) return animate(argc > 2 ? atof(argv[2]) : 8);
    if (!strcmp(argv[1], "animp")) return animatePartial(argc > 2 ? atof(argv[2]) : 8);
    if (!strcmp(argv[1], "scroll")) return scrollTest();
    static uint16_t bmp[W * H];
    if (!strcmp(argv[1], "dash")) toBGR565(dashboard(argc > 2 ? atoi(argv[2]) : 63), bmp);
    else if (!strcmp(argv[1], "bars")) toBGR565(bars(), bmp);
    else if (!strcmp(argv[1], "ramps")) toBGR565(ramps(), bmp);
    else if (!strcmp(argv[1], "png") && argc > 2) {
      NSImage *img = [[NSImage alloc] initWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
      if (!img) { fprintf(stderr, "cannot read image\n"); return 1; }
      toBGR565(img, bmp);
    } else { fprintf(stderr, "unknown command\n"); return 2; }
    return sendFrame(bmp);
  }
}
#endif
