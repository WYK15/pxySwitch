#import <Foundation/Foundation.h>

#ifndef PXYIPCProtocol_h
#define PXYIPCProtocol_h

static NSString *const kPXYMessagePortName = @"com.springboard.setproxy";

// Request keys
static NSString *const kPXYKeyAction   = @"action";
static NSString *const kPXYKeyHost     = @"host";
static NSString *const kPXYKeyPort     = @"port";
static NSString *const kPXYKeyUsername = @"username";
static NSString *const kPXYKeyPassword = @"password";
static NSString *const kPXYKeySSID     = @"ssid";

// Actions
static NSString *const kPXYActionSetProxy   = @"set";
static NSString *const kPXYActionClearProxy = @"clear";
static NSString *const kPXYActionPing       = @"ping";

// Response keys
static NSString *const kPXYKeyOK       = @"ok";
static NSString *const kPXYKeyVerified = @"verified";
static NSString *const kPXYKeyAttempts = @"attempts";
static NSString *const kPXYKeyError    = @"error";

#endif /* PXYIPCProtocol_h */
