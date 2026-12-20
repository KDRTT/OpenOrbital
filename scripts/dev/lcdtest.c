// Throwaway test: talks to the SpaceMouse Enterprise screen over USB interface 0 only.
// Protocol facts come from this project's own observation of the device (docs/enterprise-*.json); this is our own code.
//   lcdtest list              read-only: print interfaces/endpoints, claim nothing
//   lcdtest square X Y [W H]  partial update: one bright square (default 24x24)
//   lcdtest clear X Y W H     partial update: same area in near-black
// Never resets the device and never touches interface 1 (HID, used by 3DxWare).
#include <libusb.h>
#include <zlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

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

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: lcdtest list | square X Y [W H] | clear X Y W H\n"); return 2; }
  libusb_context *ctx = NULL;
  if (libusb_init(&ctx) < 0) { fprintf(stderr, "libusb_init failed\n"); return 1; }
  libusb_device_handle *h = libusb_open_device_with_vid_pid(ctx, VID, PID);
  if (!h) { fprintf(stderr, "cannot open %04x:%04x (not found, or no permission)\n", VID, PID); return 1; }

  if (!strcmp(argv[1], "list")) {
    libusb_device *dev = libusb_get_device(h);
    struct libusb_config_descriptor *cfg;
    if (libusb_get_active_config_descriptor(dev, &cfg) < 0) { fprintf(stderr, "no config\n"); return 1; }
    for (int i = 0; i < cfg->bNumInterfaces; i++) {
      const struct libusb_interface_descriptor *d = &cfg->interface[i].altsetting[0];
      printf("interface %d class %d subclass %d endpoints %d\n", d->bInterfaceNumber, d->bInterfaceClass,
             d->bInterfaceSubClass, d->bNumEndpoints);
      for (int e = 0; e < d->bNumEndpoints; e++)
        printf("  endpoint 0x%02x attrs 0x%02x maxpacket %d\n", d->endpoint[e].bEndpointAddress,
               d->endpoint[e].bmAttributes, d->endpoint[e].wMaxPacketSize);
    }
    libusb_free_config_descriptor(cfg);
    libusb_close(h); libusb_exit(ctx);
    return 0;
  }

  int clear = !strcmp(argv[1], "clear");
  int x = argc > 2 ? atoi(argv[2]) : 600, y = argc > 3 ? atoi(argv[3]) : 120;
  int w = argc > 4 ? atoi(argv[4]) : 24, hh = argc > 5 ? atoi(argv[5]) : 24;
  static uint16_t bmp[W * H];            // zero = transparent in partial mode
  uint16_t colour = clear ? 0x0001 : 0xF81F;
  for (int j = y; j < y + hh && j < H; j++)
    for (int i = x; i < x + w && i < W; i++) bmp[j * W + i] = colour;

  static uint8_t pkt[HDR + 65535];
  memset(pkt, 0, HDR);
  int clen = deflate_raw((uint8_t *)bmp, sizeof bmp, pkt + HDR, 65535);
  if (clen < 0 || clen > 65535) { fprintf(stderr, "compress failed (%d)\n", clen); return 1; }
  pkt[0] = 0x18; pkt[1] = 0x0f; pkt[2] = clen & 0xff; pkt[3] = clen >> 8;
  pkt[12] = 0; pkt[13] = 0; pkt[14] = 0; pkt[15] = 0x0f;

  int r = libusb_claim_interface(h, 0);
  if (r < 0) { fprintf(stderr, "claim interface 0 failed: %s\n", libusb_error_name(r)); return 1; }
  size_t total = HDR + clen, off = 0;
  while (off < total) {
    int chunk = total - off > 64 ? 64 : (int)(total - off), sent = 0;
    r = libusb_bulk_transfer(h, 0x01, pkt + off, chunk, &sent, 1000);
    if (r < 0) { fprintf(stderr, "bulk write failed at %zu: %s\n", off, libusb_error_name(r)); break; }
    off += sent;
  }
  printf("sent %zu of %zu bytes (%s %dx%d at %d,%d)\n", off, total, clear ? "clear" : "square", w, hh, x, y);
  libusb_release_interface(h, 0);
  libusb_close(h); libusb_exit(ctx);
  return off == total ? 0 : 1;
}
