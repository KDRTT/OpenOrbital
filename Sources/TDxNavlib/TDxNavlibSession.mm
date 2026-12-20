// TDxNavlibSession.mm — the only file that includes 3Dconnexion headers.
// Proven on SpaceMouse Enterprise + 3DxWare 1.4.3 / Navlib 0.9.1 (2026-10-16).

#import "TDxNavlibSession.h"

// OPENORBITAL_NO_NAVLIB is set by Package.swift when the 3DxWare driver's framework is not on this Mac (a build on a CI
// runner, for example). Then nothing here includes a 3Dconnexion header, and a session never opens: isAvailable is NO,
// which is what the app already handles on a Mac without the driver.
#ifndef OPENORBITAL_NO_NAVLIB
#include <3DconnexionNavlib/navlib.h>
#endif
#include <dlfcn.h>
#include <string.h>
#include <string>
#include <vector>

#ifndef OPENORBITAL_NO_NAVLIB
using namespace navlib;
#endif

// scripts/build.sh reads this string from the finished binary (a second sign next to the load commands).
#ifdef OPENORBITAL_NO_NAVLIB
extern "C" const char TDxNavlibBridgeKind[] __attribute__((used)) = "OPENORBITAL_NAVLIB_BRIDGE=stub";
#else
extern "C" const char TDxNavlibBridgeKind[] __attribute__((used)) = "OPENORBITAL_NAVLIB_BRIDGE=real";
#endif

NSErrorDomain const TDxNavlibErrorDomain = @"TDxNavlibErrorDomain";

static NSError *MakeError(long code, NSString *what) {
  return [NSError errorWithDomain:TDxNavlibErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey :
                                        [NSString stringWithFormat:@"%@ failed (navlib %ld)", what, code]}];
}

// MARK: - TDxCommand

@implementation TDxCommand
- (instancetype)initWithIdentifier:(NSString *)identifier
                             label:(NSString *)label
                            detail:(NSString *)detail
                          iconData:(NSData *)iconData
                      iconFilePath:(NSString *)iconFilePath {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _label = [label copy];
    _detail = [detail copy];
    _iconData = [iconData copy];
    _iconFilePath = [iconFilePath copy];
  }
  return self;
}
@end

#ifdef OPENORBITAL_NO_NAVLIB

static NSError *StubError() {
  return [NSError errorWithDomain:TDxNavlibErrorDomain
                             code:-1
                         userInfo:@{NSLocalizedDescriptionKey :
                                        @"This build was made without the 3DxWare driver: 3DxWare mode is not available."}];
}

@implementation TDxNavlibSession
+ (BOOL)isAvailable { return NO; }
+ (BOOL)isStub { return strstr(TDxNavlibBridgeKind, "=stub") != NULL; }
- (instancetype)initWithProfileName:(NSString *)profileName error:(NSError **)error {
  if (error) *error = StubError();
  return nil;
}
- (BOOL)publishActionSet:(NSString *)setIdentifier label:(NSString *)label commands:(NSArray<TDxCommand *> *)commands error:(NSError **)error {
  if (error) *error = StubError();
  return NO;
}
- (BOOL)setFocused:(BOOL)focused error:(NSError **)error {
  if (error) *error = StubError();
  return NO;
}
- (void)close {}
@end

#else

// MARK: - TDxNavlibSession

@implementation TDxNavlibSession {
  nlHandle_t _handle;
  std::vector<accessor_t> _accessors;
  // Navlib reads these through raw pointers; keep them alive for the session.
  std::vector<std::string> _strings;
  std::vector<SiActionNodeEx_t> _nodes;
  std::vector<SiImage_t> _images;
  NSArray<NSData *> *_iconData;
}

+ (BOOL)isStub { return strstr(TDxNavlibBridgeKind, "=stub") != NULL; }

+ (BOOL)isAvailable {
  // Weak-linked: NlCreate is NULL when the driver is not installed.
  return dlsym(RTLD_DEFAULT, "NlCreate") != NULL;
}

// Navlib writes the pressed command id here; "" means the key was released.
static long SetActiveCommand(const param_t param, const property_t, const value_t *value) {
  TDxNavlibSession *session = (__bridge TDxNavlibSession *)(void *)param;
  if (value->string.p == nullptr || value->string.length == 0) return 0;
  // The driver counts the terminating NUL in `length`; drop it (and any padding).
  size_t length = value->string.length;
  while (length > 0 && value->string.p[length - 1] == '\0') --length;
  if (length == 0) return 0;  // the driver clears the command with an empty string after a press
  NSString *identifier = [[NSString alloc] initWithBytes:value->string.p
                                                  length:length
                                                encoding:NSUTF8StringEncoding];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (session.onCommand) session.onCommand(identifier);
  });
  return 0;
}

static long IgnoreSet(const param_t, const property_t, const value_t *) { return 0; }

static long NotFound(const param_t, const property_t, value_t *) {
  return make_result_code(navlib_errc::property_not_found);
}

- (instancetype)initWithProfileName:(NSString *)profileName error:(NSError **)error {
  if (![TDxNavlibSession isAvailable]) {
    if (error) *error = MakeError(-1, @"3DxWare driver not installed; NlCreate");
    return nil;
  }
  if ((self = [super init])) {
    param_t me = (param_t)(__bridge void *)self;
    _accessors = {
        {commands_activeCommand_k, nullptr, SetActiveCommand, me},
        {motion_k, nullptr, IgnoreSet, me},
        {transaction_k, nullptr, IgnoreSet, me},
        {settings_changed_k, nullptr, IgnoreSet, me},
        {coordinate_system_k, NotFound, nullptr, me},
    };
    nlCreateOptions_t options;
    memset(&options, 0, sizeof options);
    options.size = sizeof options;
    options.bMultiThreaded = false;
    options.options = none;
    long result = NlCreate(&_handle, profileName.UTF8String, _accessors.data(), _accessors.size(), &options);
    if (result != 0) {
      if (error) *error = MakeError(result, @"NlCreate");
      return nil;
    }
  }
  return self;
}

- (void)dealloc {
  [self close];
}

- (BOOL)publishActionSet:(NSString *)setIdentifier
                   label:(NSString *)label
                commands:(NSArray<TDxCommand *> *)commands
                   error:(NSError **)error {
  if (_handle == 0) {
    if (error) *error = MakeError(-1, @"publish on a closed session");
    return NO;
  }
  // The new tree is built in its own buffers. Navlib keeps raw pointers into the tree it was given, so the previous
  // tree's strings and nodes stay alive until the new one is published (release review L5), and these buffers must never
  // reallocate once a pointer into them is taken: reserve first (id + label + detail + optional icon path per command,
  // plus the category and root strings).
  std::vector<std::string> strings;
  strings.reserve(commands.count * 4 + 8);
  auto keep = [&strings](NSString *string) -> const char * {
    strings.emplace_back(string.UTF8String ?: "");
    return strings.back().c_str();
  };
  std::vector<SiActionNodeEx_t> nodes(commands.count + 2, SiActionNodeEx_t{});
  std::vector<SiImage_t> images;

  for (NSUInteger i = 0; i < commands.count; i++) {
    TDxCommand *command = commands[i];
    SiActionNodeEx_t &node = nodes[i];
    node.size = sizeof(SiActionNodeEx_t);
    node.type = SI_ACTION_NODE;
    node.id = keep(command.identifier);
    node.label = keep(command.label);
    node.description = keep(command.detail);
    node.next = (i + 1 < commands.count) ? &nodes[i + 1] : nullptr;
  }
  SiActionNodeEx_t &category = nodes[commands.count];
  category.size = sizeof(SiActionNodeEx_t);
  category.type = SI_CATEGORY_NODE;
  category.id = keep([setIdentifier stringByAppendingString:@".category"]);
  category.label = keep(label);
  category.description = category.label;
  category.children = commands.count ? &nodes[0] : nullptr;

  SiActionNodeEx_t &root = nodes[commands.count + 1];
  root.size = sizeof(SiActionNodeEx_t);
  root.type = SI_ACTIONSET_NODE;
  root.id = keep(setIdentifier);
  root.label = category.label;
  root.description = category.label;
  root.children = &category;
  const char *rootID = root.id;

  // Icons: raw data (e_image) or a file path (e_image_file). Which formats the
  // Enterprise display draws is still being tested (milestone M2).
  NSMutableArray<NSData *> *iconData = [NSMutableArray array];
  for (NSUInteger i = 0; i < commands.count; i++) {
    TDxCommand *command = commands[i];
    SiImage_t image;
    memset(&image, 0, sizeof image);
    image.size = sizeof(SiImage_t);
    image.id = nodes[i].id;
    if (command.iconFilePath) {
      image.type = e_image_file;
      image.file.file_name = keep(command.iconFilePath);
      image.file.index = 0;
    } else if (command.iconData) {
      [iconData addObject:command.iconData];
      image.type = e_image;
      image.image.data = (const uint8_t *)command.iconData.bytes;
      image.image.size = command.iconData.length;
      image.image.index = 0;
    } else {
      continue;
    }
    images.push_back(image);
  }

  value_t tree(&root);
  long result = NlWriteValue(_handle, commands_tree_k, &tree);
  if (result != 0) {
    // Navlib still has the previous tree: its buffers stay as they are.
    if (error) *error = MakeError(result, @"write commands.tree");
    return NO;
  }
  // Navlib points into the new tree now: keep it, and only now let the previous one go. Swapping moves no string or
  // node (the vectors exchange their heap buffers), so every pointer Navlib holds stays valid.
  _strings.swap(strings);
  _nodes.swap(nodes);
  _images.swap(images);
  _iconData = [iconData copy];

  if (!_images.empty()) {
    value_t imageValue(_images.data(), _images.size());
    result = NlWriteValue(_handle, images_k, &imageValue);
    if (result != 0) {
      if (error) *error = MakeError(result, @"write images");
      return NO;
    }
  }

  value_t activeSet(rootID);
  result = NlWriteValue(_handle, commands_activeSet_k, &activeSet);
  if (result != 0) {
    if (error) *error = MakeError(result, @"write commands.activeSet");
    return NO;
  }
  return YES;
}

- (BOOL)setFocused:(BOOL)focused error:(NSError **)error {
  if (_handle == 0) {
    if (error) *error = MakeError(-1, @"focus on a closed session");
    return NO;
  }
  value_t flag((bool_t)(focused ? 1 : 0));
  long result = NlWriteValue(_handle, focus_k, &flag);
  if (result == 0) result = NlWriteValue(_handle, active_k, &flag);
  if (result != 0) {
    if (error) *error = MakeError(result, @"write focus/active");
    return NO;
  }
  return YES;
}

- (void)close {
  if (_handle != 0) {
    NlClose(_handle);
    _handle = 0;
  }
}

@end

#endif  // OPENORBITAL_NO_NAVLIB
