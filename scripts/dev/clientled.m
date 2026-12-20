// DEV ONLY: tries the official client API call that sets the LED state through the 3DxWare driver
// (kConnexionCtlSetLEDState, public header ConnexionClient.h). Must run inside an app bundle (see scripts/dev/build-clientled.sh).
//   (arguments are read from /tmp/claude-501/clientled.args: "0,1,2,3 2000" = values, delay in ms)
#import <Foundation/Foundation.h>
#import <ConnexionClient.h>
#import <ConnexionClientAPI.h>

static void handler(io_connect_t c, natural_t t, void *a) {}

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *args = [NSString stringWithContentsOfFile:@"/tmp/claude-501/clientled.args" encoding:NSUTF8StringEncoding error:nil] ?: @"0,1,0,1 2000";
    NSArray *parts = [[args stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@" "];
    NSArray *values = [parts[0] componentsSeparatedByString:@","];
    double delay = parts.count > 1 ? [parts[1] doubleValue] / 1000.0 : 2.0;
    int16_t rc = SetConnexionHandlers((ConnexionMessageHandlerProc)handler, NULL, NULL, false);
    printf("SetConnexionHandlers -> %d\n", rc);
    uint8_t name[] = "\x0bLED test app";    // Pascal string: length byte first
    uint16_t client = RegisterConnexionClient(kConnexionClientWildcard, name, kConnexionClientModePlugin, kConnexionMaskAll);
    printf("RegisterConnexionClient -> client id %u\n", client); fflush(stdout);
    for (NSString *v in values) {
      int32_t result = -1;
      int16_t r = ConnexionClientControl(client, kConnexionCtlSetLEDState, (int32_t)v.intValue, &result);
      printf("SetLEDState %d -> return %d, result %d\n", v.intValue, r, result); fflush(stdout);
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, delay, false);
    }
    UnregisterConnexionClient(client);
    CleanupConnexionHandlers();
    printf("done\n");
  }
  return 0;
}
