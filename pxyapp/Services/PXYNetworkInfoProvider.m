#import "PXYNetworkInfoProvider.h"
#import "PXYProxyManager.h"
#import <ifaddrs.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>

@implementation PXYNetworkInfoItem
- (instancetype)initWithTitle:(NSString *)title value:(NSString *)value {
    self = [super init];
    if (self) {
        _title = [title copy];
        _value = [value copy];
    }
    return self;
}
@end

@implementation PXYNetworkInfoSection
- (instancetype)initWithHeaderTitle:(NSString *)headerTitle items:(NSArray<PXYNetworkInfoItem *> *)items {
    self = [super init];
    if (self) {
        _headerTitle = [headerTitle copy];
        _items = [items copy];
    }
    return self;
}
@end

@implementation PXYNetworkInfoProvider

+ (NSArray<PXYNetworkInfoSection *> *)fetchAllNetworkSections {
    NSMutableArray<PXYNetworkInfoSection *> *sections = [NSMutableArray array];

    // 1. Wi-Fi & Active Proxy section
    PXYProxyManager *manager = [PXYProxyManager sharedManager];
    NSString *ssid = [manager currentWiFiSSID] ?: @"未连接";
    PXYProxyConfig *activeProxy = [manager currentSystemProxy];

    NSMutableArray<PXYNetworkInfoItem *> *wifiItems = [NSMutableArray array];
    [wifiItems addObject:[[PXYNetworkInfoItem alloc] initWithTitle:@"Wi-Fi SSID" value:ssid]];
    if (activeProxy) {
        [wifiItems addObject:[[PXYNetworkInfoItem alloc] initWithTitle:@"当前代理" value:activeProxy.endpointString]];
        if (activeProxy.authEnabled && activeProxy.username.length > 0) {
            [wifiItems addObject:[[PXYNetworkInfoItem alloc] initWithTitle:@"代理账号" value:activeProxy.username]];
        }
    } else {
        [wifiItems addObject:[[PXYNetworkInfoItem alloc] initWithTitle:@"当前代理" value:@"未开启"]];
    }
    [sections addObject:[[PXYNetworkInfoSection alloc] initWithHeaderTitle:@"Wi-Fi 与代理" items:wifiItems]];

    // 2. Network interfaces
    NSMutableDictionary<NSString *, NSMutableArray<PXYNetworkInfoItem *> *> *ifaceMap = [NSMutableDictionary dictionary];
    struct ifaddrs *allInterfaces = NULL;
    if (getifaddrs(&allInterfaces) == 0 && allInterfaces) {
        for (struct ifaddrs *cursor = allInterfaces; cursor != NULL; cursor = cursor->ifa_next) {
            if (!cursor->ifa_addr || !cursor->ifa_name) {
                continue;
            }
            sa_family_t family = cursor->ifa_addr->sa_family;
            if (family != AF_INET && family != AF_INET6) {
                continue;
            }

            NSString *name = [NSString stringWithUTF8String:cursor->ifa_name];
            char addrBuf[INET6_ADDRSTRLEN] = {0};
            NSString *label = nil;

            if (family == AF_INET) {
                struct sockaddr_in *addr4 = (struct sockaddr_in *)cursor->ifa_addr;
                if (inet_ntop(AF_INET, &addr4->sin_addr, addrBuf, INET_ADDRSTRLEN)) {
                    label = @"IPv4";
                }
            } else {
                struct sockaddr_in6 *addr6 = (struct sockaddr_in6 *)cursor->ifa_addr;
                if (inet_ntop(AF_INET6, &addr6->sin6_addr, addrBuf, INET6_ADDRSTRLEN)) {
                    label = @"IPv6";
                }
            }

            if (label && addrBuf[0] != '\0') {
                if (!ifaceMap[name]) {
                    ifaceMap[name] = [NSMutableArray array];
                }
                NSString *ipStr = [NSString stringWithUTF8String:addrBuf];
                [ifaceMap[name] addObject:[[PXYNetworkInfoItem alloc] initWithTitle:label value:ipStr]];
            }
        }
        freeifaddrs(allInterfaces);
    }

    // Sort interfaces so en0 (Wi-Fi) and pdp_ip0 (Cellular) appear first
    NSArray<NSString *> *sortedNames = [[ifaceMap allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSInteger rankA = [a isEqualToString:@"en0"] ? 0 : ([a isEqualToString:@"pdp_ip0"] ? 1 : 2);
        NSInteger rankB = [b isEqualToString:@"en0"] ? 0 : ([b isEqualToString:@"pdp_ip0"] ? 1 : 2);
        if (rankA != rankB) {
            return rankA < rankB ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a compare:b];
    }];

    for (NSString *name in sortedNames) {
        NSString *displayHeader = [name isEqualToString:@"en0"]
            ? @"en0 (Wi-Fi)"
            : ([name isEqualToString:@"pdp_ip0"] ? @"pdp_ip0 (蜂窝网络)" : name);
        [sections addObject:[[PXYNetworkInfoSection alloc] initWithHeaderTitle:displayHeader items:ifaceMap[name]]];
    }

    return sections;
}

@end
