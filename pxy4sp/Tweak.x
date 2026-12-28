#import <Foundation/Foundation.h>
#import <CFNetwork/CFNetwork.h>
#import "WFHeaders.h"
#import "PXYIPCProtocol.h"

static BOOL pxy_isEmptyString(NSString *str) {
    return str == nil || ![str isKindOfClass:[NSString class]] || str.length == 0;
}

static NSOperationQueue *pxy_saveOperationQueue(void) {
    static NSOperationQueue *queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = [[NSOperationQueue alloc] init];
        queue.name = @"com.oel.pxy4sp.saveQueue";
        queue.maxConcurrentOperationCount = 1;
    });
    return queue;
}

static NSString *pxy_resolveCurrentSSID(NSString *fallbackSSID) {
    WFClient *wifiClient = [WFClient sharedInstance];
    // On iOS 15/16 rootless, WFClient initializes asynchronously on first access.
    // Poll briefly so the very first request succeeds without requiring a second click.
    for (int i = 0; i < 15; i++) {
        NSString *ssid = [[[wifiClient interface] currentNetwork] ssid];
        if (!pxy_isEmptyString(ssid)) {
            return ssid;
        }
        [NSThread sleepForTimeInterval:0.1];
    }
    if (!pxy_isEmptyString(fallbackSSID)) {
        return fallbackSSID;
    }
    return nil;
}

static BOOL pxy_verifySystemProxy(NSString *expectedHost, NSNumber *expectedPort) {
    CFDictionaryRef rawDict = CFNetworkCopySystemProxySettings();
    if (!rawDict) {
        return NO;
    }
    NSDictionary *settings = CFBridgingRelease(rawDict);

    BOOL httpEnabled = [settings[@"HTTPEnable"] boolValue];
    BOOL httpsEnabled = [settings[@"HTTPSEnable"] boolValue];

    if (pxy_isEmptyString(expectedHost) || expectedPort == nil) {
        return !httpEnabled && !httpsEnabled;
    }

    NSString *currentHost = settings[@"HTTPProxy"];
    NSNumber *currentPort = settings[@"HTTPPort"];
    return httpEnabled
        && [currentHost isKindOfClass:[NSString class]]
        && [currentHost isEqualToString:expectedHost]
        && [currentPort integerValue] == [expectedPort integerValue];
}

static NSError *pxy_executeSaveOperation(NSString *ssid,
                                         NSString *proxyHost,
                                         NSNumber *proxyPort,
                                         NSString *authUsername,
                                         NSString *authPassword) {
    BOOL isClearing = pxy_isEmptyString(proxyHost) || proxyPort == nil;
    BOOL authenticated = !isClearing && !pxy_isEmptyString(authUsername) && !pxy_isEmptyString(authPassword);

    NSDictionary *defaultDict = [WFSettingsProxy defaultProxyConfiguration];
    NSMutableDictionary *newSettingsDict = defaultDict
        ? [defaultDict mutableCopy]
        : [NSMutableDictionary dictionary];

    if (!isClearing) {
        newSettingsDict[@"HTTPEnable"] = @(1);
        newSettingsDict[@"HTTPPort"] = proxyPort;
        newSettingsDict[@"HTTPProxy"] = proxyHost;

        newSettingsDict[@"HTTPSEnable"] = @(1);
        newSettingsDict[@"HTTPSPort"] = proxyPort;
        newSettingsDict[@"HTTPSProxy"] = proxyHost;
        newSettingsDict[@"ProxyAutoConfigEnable"] = @(0);
        newSettingsDict[@"ProxyAutoDiscoveryEnable"] = @(0);
    } else {
        newSettingsDict[@"HTTPEnable"] = @(0);
        newSettingsDict[@"HTTPSEnable"] = @(0);
        newSettingsDict[@"HTTPProxyAuthenticated"] = @(0);
        [newSettingsDict removeObjectForKey:@"HTTPProxy"];
        [newSettingsDict removeObjectForKey:@"HTTPPort"];
        [newSettingsDict removeObjectForKey:@"HTTPSProxy"];
        [newSettingsDict removeObjectForKey:@"HTTPSPort"];
        [newSettingsDict removeObjectForKey:@"HTTPProxyUsername"];
    }

    if (authenticated) {
        newSettingsDict[@"HTTPProxyAuthenticated"] = @(1);
        newSettingsDict[@"HTTPProxyUsername"] = authUsername;
    }

    WFSettingsProxy *newSettings = [[WFSettingsProxy alloc] initWithDictionary:newSettingsDict];
    if (authenticated) {
        [newSettings setPassword:authPassword];
    }

    WFSaveSettingsOperation *saveOp = [[WFSaveSettingsOperation alloc] initWithSSID:ssid
                                                                           settings:@[newSettings]];
    [saveOp setCurrentNetwork:YES];

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __weak WFSaveSettingsOperation *weakOp = saveOp;
    saveOp.completionBlock = ^{
        dispatch_semaphore_signal(sem);
    };

    [pxy_saveOperationQueue() addOperation:saveOp];

    long waitResult = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)));
    if (waitResult != 0) {
        NSLog(@"[pxy4sp] WFSaveSettingsOperation timed out for SSID: %@", ssid);
        return [NSError errorWithDomain:@"com.oel.pxy4sp"
                                   code:-1002
                               userInfo:@{NSLocalizedDescriptionKey: @"保存 Wi-Fi 代理配置超时"}];
    }

    WFSaveSettingsOperation *strongOp = weakOp;
    if (strongOp && [strongOp respondsToSelector:@selector(error)] && strongOp.error) {
        NSLog(@"[pxy4sp] WFSaveSettingsOperation error: %@", strongOp.error);
        return strongOp.error;
    }
    return nil;
}

static NSDictionary *pxy_applyProxyRequest(NSDictionary *request) {
    NSString *action = request[kPXYKeyAction];
    if ([action isEqualToString:kPXYActionPing]) {
        NSString *ssid = [[[[WFClient sharedInstance] interface] currentNetwork] ssid];
        return @{
            kPXYKeyOK: @YES,
            kPXYKeySSID: ssid ?: @""
        };
    }

    BOOL isClear = [action isEqualToString:kPXYActionClearProxy];
    NSString *proxyHost = isClear ? nil : request[kPXYKeyHost];
    NSNumber *proxyPort = isClear ? nil : request[kPXYKeyPort];
    NSString *authUsername = isClear ? nil : request[kPXYKeyUsername];
    NSString *authPassword = isClear ? nil : request[kPXYKeyPassword];
    NSString *fallbackSSID = request[kPXYKeySSID];

    NSString *currentSSID = pxy_resolveCurrentSSID(fallbackSSID);
    if (pxy_isEmptyString(currentSSID)) {
        NSLog(@"[pxy4sp] Failed to resolve current Wi-Fi SSID");
        return @{
            kPXYKeyOK: @NO,
            kPXYKeyError: @"未连接到 Wi-Fi 或无法获取当前网络名称"
        };
    }

    NSError *lastError = nil;
    BOOL verified = NO;
    NSInteger attempts = 0;

    // On rootless iOS 15/16, the first WFSaveSettingsOperation may only hydrate WiFiKit's profile cache.
    // Verify via CFNetworkCopySystemProxySettings and transparently retry if not yet applied.
    for (int attempt = 1; attempt <= 3; attempt++) {
        attempts = attempt;
        lastError = pxy_executeSaveOperation(currentSSID, proxyHost, proxyPort, authUsername, authPassword);

        // Give configd / WiFiKit a brief moment to propagate to SCDynamicStore.
        for (int poll = 0; poll < 5; poll++) {
            [NSThread sleepForTimeInterval:0.12];
            if (pxy_verifySystemProxy(proxyHost, proxyPort)) {
                verified = YES;
                break;
            }
        }

        if (verified) {
            break;
        }
        NSLog(@"[pxy4sp] Attempt %d did not verify yet for SSID %@, retrying...", attempt, currentSSID);
    }

    BOOL ok = verified || (lastError == nil);
    NSMutableDictionary *response = [NSMutableDictionary dictionaryWithDictionary:@{
        kPXYKeyOK: @(ok),
        kPXYKeyVerified: @(verified),
        kPXYKeyAttempts: @(attempts),
        kPXYKeySSID: currentSSID
    }];
    if (!ok && lastError) {
        response[kPXYKeyError] = lastError.localizedDescription ?: @"设置代理失败";
    }
    NSLog(@"[pxy4sp] Apply result: %@", response);
    return response;
}

static CFDataRef pxy_messagePortCallback(CFMessagePortRef local, SInt32 msgid, CFDataRef data, void *info) {
    @autoreleasepool {
        NSDictionary *reply = nil;
        if (!data) {
            reply = @{kPXYKeyOK: @NO, kPXYKeyError: @"空请求数据"};
        } else {
            NSError *err = nil;
            id jsonObj = [NSJSONSerialization JSONObjectWithData:(__bridge NSData *)data options:0 error:&err];
            if (err || ![jsonObj isKindOfClass:[NSDictionary class]]) {
                NSLog(@"[pxy4sp] Invalid JSON request: %@", err);
                reply = @{kPXYKeyOK: @NO, kPXYKeyError: @"请求格式错误"};
            } else {
                reply = pxy_applyProxyRequest((NSDictionary *)jsonObj);
            }
        }

        NSError *encodeErr = nil;
        NSData *replyData = [NSJSONSerialization dataWithJSONObject:reply options:0 error:&encodeErr];
        if (!replyData || encodeErr) {
            return NULL;
        }
        return (CFDataRef)CFBridgingRetain(replyData);
    }
}

static void pxy_startIPCThread(void) {
    NSThread *ipcThread = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            CFMessagePortRef localPort = CFMessagePortCreateLocal(
                kCFAllocatorDefault,
                (__bridge CFStringRef)kPXYMessagePortName,
                pxy_messagePortCallback,
                NULL,
                NULL
            );
            if (!localPort) {
                NSLog(@"[pxy4sp] Failed to create local CFMessagePort: %@", kPXYMessagePortName);
                return;
            }
            CFRunLoopSourceRef runLoopSource = CFMessagePortCreateRunLoopSource(kCFAllocatorDefault, localPort, 0);
            CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, kCFRunLoopCommonModes);
            CFRelease(runLoopSource);
            NSLog(@"[pxy4sp] Local CFMessagePort established on dedicated thread");
            CFRunLoopRun();
            CFRelease(localPort);
        }
    }];
    ipcThread.name = @"com.oel.pxy4sp.ipc";
    [ipcThread start];
}

%ctor {
    NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
    if ([bundleId isEqualToString:@"com.apple.springboard"]) {
        pxy_startIPCThread();

        // Pre-warm WFClient shortly after SpringBoard launch so the first proxy request is instant.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            WFClient *client = [WFClient sharedInstance];
            (void)[client interface];
            NSLog(@"[pxy4sp] WFClient pre-warmed");
        });
    }
}
