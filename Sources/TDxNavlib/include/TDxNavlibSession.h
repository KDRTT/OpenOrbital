// TDxNavlibSession — a small Objective-C wrapper around the 3Dconnexion
// Navigation Library (Navlib). Plain Objective-C so Swift can import it.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One command the user can assign to a SpaceMouse key.
@interface TDxCommand : NSObject
/// Stable id: A–Z, a–z, 0–9, '_', '-', '.' only. Never localised.
@property (nonatomic, copy, readonly) NSString *identifier;
/// Short label shown on the device display.
@property (nonatomic, copy, readonly) NSString *label;
/// Tooltip text in the 3Dconnexion settings.
@property (nonatomic, copy, readonly) NSString *detail;
/// Optional icon as raw image data (PNG, SVG, …), keyed to the command by its identifier.
@property (nonatomic, copy, readonly, nullable) NSData *iconData;
/// Optional icon as a file path. Used instead of `iconData` when set.
@property (nonatomic, copy, readonly, nullable) NSString *iconFilePath;

- (instancetype)initWithIdentifier:(NSString *)identifier
                             label:(NSString *)label
                            detail:(NSString *)detail
                          iconData:(nullable NSData *)iconData
                      iconFilePath:(nullable NSString *)iconFilePath NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

/// One open connection to the Navlib. Closing it hands the device back to
/// whatever app is in front — writing focus = false alone does not.
@interface TDxNavlibSession : NSObject

/// True when the 3DxWare driver (and its Navlib framework) is installed.
+ (BOOL)isAvailable;

/// True only in a build made without the 3DxWare driver's framework (OPENORBITAL_NO_NAVLIB=1): a stub that never opens
/// a session. A release must be a real build; scripts/build.sh refuses a stub.
@property (class, readonly) BOOL isStub;

/// Called on the main thread with the command id when a key is pressed.
/// Release events (empty id) are filtered out.
@property (nonatomic, copy, nullable) void (^onCommand)(NSString *commandIdentifier);

/// Opens a connection. `profileName` is the name 3DxWare shows and stores the
/// user's key assignments under — keep it stable across releases.
- (nullable instancetype)initWithProfileName:(NSString *)profileName
                                       error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Publishes one action set (root → one category → commands) and makes it active.
- (BOOL)publishActionSet:(NSString *)setIdentifier
                   label:(NSString *)label
                commands:(NSArray<TDxCommand *> *)commands
                   error:(NSError **)error;

/// Claims (or releases) 3D mouse input and the display for this connection.
- (BOOL)setFocused:(BOOL)focused error:(NSError **)error;

/// Closes the connection. Safe to call more than once.
- (void)close;

@end

/// Error domain for TDxNavlibSession; `code` is the raw Navlib result code.
FOUNDATION_EXPORT NSErrorDomain const TDxNavlibErrorDomain;

NS_ASSUME_NONNULL_END
