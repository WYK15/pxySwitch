#import "PXYProxyManager.h"
#import <CFNetwork/CFNetwork.h>
#import "WFHeaders.h"
#import "PXYIPCProtocol.h"
#import "PXYUtil.h"

static NSString *const kPXYSavedProxiesKey = @"com.oel.pxyapp.savedProxies";
static NSString *const kPXYLastScanPortKey = @"com.oel.pxyapp.lastScanPort";
static NSUInteger const kPXYMaxSavedProxies = 20;

@interface PXYProxyManager ()
@property (nonatomic, strong) dispatch_queue_t ipcQueue;
@property (nonatomic, strong) NSMutableArray<PXYProxyConfig *> *mutableSavedProxies;
@end

@implementation PXYProxyManager

+ (instancetype)sharedManager {
    static PXYProxyManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PXYProxyManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _ipcQueue = dispatch_queue_create("com.oel.pxyapp.ipc", DISPATCH_QUEUE_SERIAL);
        _mutableSavedProxies = [NSMutableArray array];
        [self loadSavedProxies];
    }
    return self;
}

#pragma mark - Live Status

- (nullable NSString *)currentWiFiSSID {
    WFClient *wifiClient = [WFClient sharedInstance];
    NSString *ssid = [[[wifiClient interface] currentNetwork] ssid];
    if ([ssid isKindOfClass:[NSString class]] && ssid.length > 0) {
        return ssid;
    }
    return nil;
}

- (nullable PXYProxyConfig *)currentSystemProxy {
    CFDictionaryRef rawDict = CFNetworkCopySystemProxySettings();
    if (!rawDict) {
        return nil;
    }
    NSDictionary *settings = CFBridgingRelease(rawDict);

    BOOL httpEnabled = [settings[@"HTTPEnable"] boolValue];
    BOOL httpsEnabled = [settings[@"HTTPSEnable"] boolValue];
    if (!httpEnabled && !httpsEnabled) {
        return nil;
    }

    NSString *host = httpEnabled ? settings[@"HTTPProxy"] : settings[@"HTTPSProxy"];
    NSNumber *port = httpEnabled ? settings[@"HTTPPort"] : settings[@"HTTPSPort"];
    if (![host isKindOfClass:[NSString class]] || host.length == 0 || ![port isKindOfClass:[NSNumber class]]) {
        return nil;
    }

    BOOL authEnabled = [settings[@"HTTPProxyAuthenticated"] boolValue];
    NSString *username = settings[@"HTTPProxyUsername"];
    return [[PXYProxyConfig alloc] initWithHost:host
                                           port:port.integerValue
                                    authEnabled:authEnabled
                                       username:username
                                       password:nil];
}

#pragma mark - IPC Actions

- (void)applyProxy:(PXYProxyConfig *)config completion:(PXYProxyActionCompletion)completion {
    if (!config || config.host.length == 0 || !PXYIsValidPort(config.port)) {
        if (completion) {
            completion(NO, @"代理地址或端口无效");
        }
        return;
    }

    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[kPXYKeyAction] = kPXYActionSetProxy;
    payload[kPXYKeyHost] = config.host;
    payload[kPXYKeyPort] = @(config.port);

    if (config.authEnabled && config.username.length > 0 && config.password.length > 0) {
        payload[kPXYKeyUsername] = config.username;
        payload[kPXYKeyPassword] = config.password;
    }

    NSString *ssid = [self currentWiFiSSID];
    if (ssid.length > 0) {
        payload[kPXYKeySSID] = ssid;
    }

    PXYProxyConfig *configCopy = [config copy];
    [self sendIPCRequest:payload completion:^(BOOL ok, NSDictionary * _Nullable reply, NSString * _Nullable errorMsg) {
        if (ok) {
            configCopy.lastUsedAt = [[NSDate date] timeIntervalSince1970];
            [self saveOrUpdateProxy:configCopy];
        }
        if (completion) {
            NSString *msg = ok ? [NSString stringWithFormat:@"代理已设置为 %@", configCopy.endpointString] : (errorMsg ?: @"设置代理失败");
            completion(ok, msg);
        }
    }];
}

- (void)clearProxyWithCompletion:(PXYProxyActionCompletion)completion {
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[kPXYKeyAction] = kPXYActionClearProxy;

    NSString *ssid = [self currentWiFiSSID];
    if (ssid.length > 0) {
        payload[kPXYKeySSID] = ssid;
    }

    [self sendIPCRequest:payload completion:^(BOOL ok, NSDictionary * _Nullable reply, NSString * _Nullable errorMsg) {
        if (completion) {
            NSString *msg = ok ? @"代理已清除" : (errorMsg ?: @"清除代理失败");
            completion(ok, msg);
        }
    }];
}

- (void)sendIPCRequest:(NSDictionary *)payload
            completion:(void (^)(BOOL ok, NSDictionary * _Nullable reply, NSString * _Nullable errorMsg))completion {
    dispatch_async(self.ipcQueue, ^{
        NSError *jsonErr = nil;
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonErr];
        if (!jsonData || jsonErr) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, nil, @"请求序列化失败");
            });
            return;
        }

        CFMessagePortRef remotePort = CFMessagePortCreateRemote(kCFAllocatorDefault, (__bridge CFStringRef)kPXYMessagePortName);
        if (!remotePort) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion(NO, nil, @"无法连接 SpringBoard 服务 (pxy4sp)，请确认插件已加载并注销重启");
                }
            });
            return;
        }

        CFDataRef rawReply = NULL;
        SInt32 status = CFMessagePortSendRequest(
            remotePort,
            0,
            (__bridge CFDataRef)jsonData,
            2.0,
            12.0,
            kCFRunLoopDefaultMode,
            &rawReply
        );
        CFRelease(remotePort);

        if (status != kCFMessagePortSuccess) {
            if (rawReply) CFRelease(rawReply);
            NSString *errText = (status == kCFMessagePortReceiveTimeout)
                ? @"等待 SpringBoard 响应超时"
                : [NSString stringWithFormat:@"IPC 通信失败 (code: %d)", (int)status];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, nil, errText);
            });
            return;
        }

        NSDictionary *replyDict = nil;
        if (rawReply) {
            NSData *replyData = CFBridgingRelease(rawReply);
            id parsed = [NSJSONSerialization JSONObjectWithData:replyData options:0 error:nil];
            if ([parsed isKindOfClass:[NSDictionary class]]) {
                replyDict = parsed;
            }
        }

        BOOL ok = replyDict ? [replyDict[kPXYKeyOK] boolValue] : YES;
        NSString *errText = replyDict[kPXYKeyError];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(ok, replyDict, errText);
        });
    });
}

#pragma mark - Persistence

- (void)loadSavedProxies {
    NSArray *rawList = [[NSUserDefaults standardUserDefaults] arrayForKey:kPXYSavedProxiesKey];
    [self.mutableSavedProxies removeAllObjects];
    for (id item in rawList) {
        PXYProxyConfig *cfg = [[PXYProxyConfig alloc] initWithDictionary:item];
        if (cfg) {
            [self.mutableSavedProxies addObject:cfg];
        }
    }
}

- (void)persistSavedProxies {
    NSMutableArray *serialized = [NSMutableArray arrayWithCapacity:self.mutableSavedProxies.count];
    for (PXYProxyConfig *cfg in self.mutableSavedProxies) {
        [serialized addObject:[cfg toDictionary]];
    }
    [[NSUserDefaults standardUserDefaults] setObject:serialized forKey:kPXYSavedProxiesKey];
}

- (NSArray<PXYProxyConfig *> *)savedProxies {
    return [self.mutableSavedProxies copy];
}

- (void)saveOrUpdateProxy:(PXYProxyConfig *)config {
    if (!config || config.host.length == 0) {
        return;
    }
    NSInteger existingIndex = NSNotFound;
    for (NSUInteger i = 0; i < self.mutableSavedProxies.count; i++) {
        if ([self.mutableSavedProxies[i] matchesEndpointOfConfig:config]) {
            existingIndex = i;
            break;
        }
    }
    if (existingIndex != NSNotFound) {
        [self.mutableSavedProxies removeObjectAtIndex:existingIndex];
    }
    [self.mutableSavedProxies insertObject:[config copy] atIndex:0];
    while (self.mutableSavedProxies.count > kPXYMaxSavedProxies) {
        [self.mutableSavedProxies removeLastObject];
    }
    [self persistSavedProxies];
}

- (void)removeProxyAtIndex:(NSUInteger)index {
    if (index >= self.mutableSavedProxies.count) {
        return;
    }
    [self.mutableSavedProxies removeObjectAtIndex:index];
    [self persistSavedProxies];
}

- (NSInteger)lastScanPort {
    NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:kPXYLastScanPortKey];
    return PXYIsValidPort(saved) ? saved : 8888;
}

- (void)setLastScanPort:(NSInteger)lastScanPort {
    if (PXYIsValidPort(lastScanPort)) {
        [[NSUserDefaults standardUserDefaults] setInteger:lastScanPort forKey:kPXYLastScanPortKey];
    }
}

@end
