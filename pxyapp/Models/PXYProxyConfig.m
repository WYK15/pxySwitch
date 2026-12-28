#import "PXYProxyConfig.h"
#import "PXYUtil.h"

@implementation PXYProxyConfig

- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                 authEnabled:(BOOL)authEnabled
                    username:(nullable NSString *)username
                    password:(nullable NSString *)password {
    self = [super init];
    if (self) {
        _host = [PXYNormalizeHost(host) copy];
        _port = port;
        _authEnabled = authEnabled;
        _username = [username copy];
        _password = [password copy];
        _lastUsedAt = [[NSDate date] timeIntervalSince1970];
    }
    return self;
}

- (nullable instancetype)initWithDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *host = dict[@"host"];
    NSNumber *port = dict[@"port"];
    if (![host isKindOfClass:[NSString class]] || host.length == 0 || ![port isKindOfClass:[NSNumber class]]) {
        return nil;
    }
    self = [self initWithHost:host
                         port:port.integerValue
                  authEnabled:[dict[@"authEnabled"] boolValue]
                     username:dict[@"username"]
                     password:dict[@"password"]];
    if (self && [dict[@"lastUsedAt"] isKindOfClass:[NSNumber class]]) {
        self.lastUsedAt = [dict[@"lastUsedAt"] doubleValue];
    }
    return self;
}

- (NSDictionary *)toDictionary {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"host"] = PXYSafeString(self.host);
    dict[@"port"] = @(self.port);
    dict[@"authEnabled"] = @(self.authEnabled);
    if (self.username.length > 0) {
        dict[@"username"] = self.username;
    }
    if (self.password.length > 0) {
        dict[@"password"] = self.password;
    }
    dict[@"lastUsedAt"] = @(self.lastUsedAt);
    return dict;
}

- (id)copyWithZone:(NSZone *)zone {
    PXYProxyConfig *copy = [[PXYProxyConfig allocWithZone:zone] initWithHost:self.host
                                                                        port:self.port
                                                                 authEnabled:self.authEnabled
                                                                    username:self.username
                                                                    password:self.password];
    copy.lastUsedAt = self.lastUsedAt;
    return copy;
}

- (NSString *)endpointString {
    if ([self.host containsString:@":"]) {
        return [NSString stringWithFormat:@"[%@]:%ld", self.host, (long)self.port];
    }
    return [NSString stringWithFormat:@"%@:%ld", self.host, (long)self.port];
}

- (BOOL)matchesEndpointOfConfig:(nullable PXYProxyConfig *)other {
    if (!other) {
        return NO;
    }
    return [self.host caseInsensitiveCompare:other.host] == NSOrderedSame && self.port == other.port;
}

@end
