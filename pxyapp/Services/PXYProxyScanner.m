#import "PXYProxyScanner.h"
#import <ifaddrs.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <stdatomic.h>

@interface PXYProxyScanner ()
@property (nonatomic, assign, readwrite, getter=isScanning) BOOL scanning;
@property (nonatomic, assign) _Atomic(BOOL) cancelled;
@property (nonatomic, assign) NSUInteger scanSessionID;
@end

@implementation PXYProxyScanner

- (void)cancelScan {
    atomic_store(&_cancelled, YES);
    self.scanning = NO;
}

- (void)startScanOnPort:(NSInteger)port
               progress:(nullable void (^)(float progress))progressHandler
              foundHost:(nullable void (^)(PXYProxyConfig *config))foundHandler
             completion:(void (^)(NSArray<PXYProxyConfig *> *results, NSString * _Nullable errorMessage))completion {
    [self cancelScan];

    self.scanSessionID += 1;
    NSUInteger currentSession = self.scanSessionID;
    atomic_store(&_cancelled, NO);
    self.scanning = YES;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        uint32_t localIP = 0;
        uint32_t netmask = 0;
        if (![self fetchWiFiIPv4:&localIP netmask:&netmask]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.scanSessionID == currentSession) {
                    self.scanning = NO;
                }
                if (completion) {
                    completion(@[], @"未检测到 Wi-Fi (en0) IPv4 地址，请先连接 Wi-Fi");
                }
            });
            return;
        }

        // If subnet is wider than /22 (e.g. /16 corporate Wi-Fi), narrow to /24 around local IP
        // so scanning finishes in ~1-2 seconds instead of tens of thousands of hosts.
        uint32_t effectiveMask = netmask;
        uint32_t hostCount = (~effectiveMask);
        if (hostCount > 1024 || hostCount < 2) {
            effectiveMask = 0xFFFFFF00; // /24
        }

        uint32_t networkAddr = localIP & effectiveMask;
        uint32_t broadcastAddr = networkAddr | (~effectiveMask);
        uint32_t totalHosts = (broadcastAddr > networkAddr + 1) ? (broadcastAddr - networkAddr - 1) : 0;

        if (totalHosts == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.scanSessionID == currentSession) {
                    self.scanning = NO;
                }
                if (completion) {
                    completion(@[], @"当前子网无可扫描地址");
                }
            });
            return;
        }

        dispatch_queue_t workerQueue = dispatch_queue_create("com.oel.pxyapp.scanner", DISPATCH_QUEUE_CONCURRENT);
        dispatch_group_t group = dispatch_group_create();
        dispatch_semaphore_t concurrencyLimit = dispatch_semaphore_create(64);

        NSMutableArray<NSNumber *> *foundIPs = [NSMutableArray array];
        __block _Atomic(uint32_t) completedCount = 0;

        for (uint32_t ipVal = networkAddr + 1; ipVal < broadcastAddr; ipVal++) {
            if (atomic_load(&self->_cancelled)) {
                break;
            }
            if (ipVal == localIP) {
                atomic_fetch_add(&completedCount, 1);
                continue;
            }

            dispatch_semaphore_wait(concurrencyLimit, DISPATCH_TIME_FOREVER);
            if (atomic_load(&self->_cancelled)) {
                dispatch_semaphore_signal(concurrencyLimit);
                break;
            }

            dispatch_group_async(group, workerQueue, ^{
                @try {
                    if (!atomic_load(&self->_cancelled)) {
                        NSString *ipStr = [self uint32ToIPAddress:ipVal];
                        if ([self checkTCPPort:(int)port atIPv4:ipStr timeout:0.25]) {
                            @synchronized (foundIPs) {
                                [foundIPs addObject:@(ipVal)];
                            }
                            if (foundHandler && !atomic_load(&self->_cancelled)) {
                                PXYProxyConfig *cfg = [[PXYProxyConfig alloc] initWithHost:ipStr
                                                                                      port:port
                                                                               authEnabled:NO
                                                                                  username:nil
                                                                                  password:nil];
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    if (self.scanSessionID == currentSession && !atomic_load(&self->_cancelled)) {
                                        foundHandler(cfg);
                                    }
                                });
                            }
                        }
                    }
                } @finally {
                    uint32_t done = atomic_fetch_add(&completedCount, 1) + 1;
                    dispatch_semaphore_signal(concurrencyLimit);

                    if (progressHandler && (done % 8 == 0 || done == totalHosts)) {
                        float pct = MIN(1.0f, (float)done / (float)totalHosts);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (self.scanSessionID == currentSession && !atomic_load(&self->_cancelled)) {
                                progressHandler(pct);
                            }
                        });
                    }
                }
            });
        }

        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

        BOOL wasCancelled = atomic_load(&self->_cancelled);
        NSArray<NSNumber *> *sortedIPs;
        @synchronized (foundIPs) {
            sortedIPs = [foundIPs sortedArrayUsingSelector:@selector(compare:)];
        }

        NSMutableArray<PXYProxyConfig *> *results = [NSMutableArray arrayWithCapacity:sortedIPs.count];
        for (NSNumber *num in sortedIPs) {
            NSString *ipStr = [self uint32ToIPAddress:num.unsignedIntValue];
            [results addObject:[[PXYProxyConfig alloc] initWithHost:ipStr
                                                               port:port
                                                        authEnabled:NO
                                                           username:nil
                                                           password:nil]];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.scanSessionID == currentSession) {
                self.scanning = NO;
            }
            if (completion && !wasCancelled) {
                completion(results, nil);
            }
        });
    });
}

#pragma mark - Network Helpers

- (BOOL)fetchWiFiIPv4:(uint32_t *)outIP netmask:(uint32_t *)outMask {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0 || !interfaces) {
        return NO;
    }

    BOOL found = NO;
    for (struct ifaddrs *cursor = interfaces; cursor != NULL; cursor = cursor->ifa_next) {
        if (!cursor->ifa_addr || !cursor->ifa_name) {
            continue;
        }
        if (cursor->ifa_addr->sa_family == AF_INET && strcmp(cursor->ifa_name, "en0") == 0) {
            struct sockaddr_in *addr = (struct sockaddr_in *)cursor->ifa_addr;
            *outIP = ntohl(addr->sin_addr.s_addr);
            if (cursor->ifa_netmask) {
                struct sockaddr_in *mask = (struct sockaddr_in *)cursor->ifa_netmask;
                *outMask = ntohl(mask->sin_addr.s_addr);
            } else {
                *outMask = 0xFFFFFF00;
            }
            found = YES;
            break;
        }
    }

    freeifaddrs(interfaces);
    return found;
}

- (NSString *)uint32ToIPAddress:(uint32_t)ip {
    return [NSString stringWithFormat:@"%u.%u.%u.%u",
            (ip >> 24) & 0xFF,
            (ip >> 16) & 0xFF,
            (ip >> 8) & 0xFF,
            ip & 0xFF];
}

- (BOOL)checkTCPPort:(int)port atIPv4:(NSString *)ip timeout:(NSTimeInterval)timeout {
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) {
        return NO;
    }

    int flags = fcntl(sock, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(sock, F_SETFL, flags | O_NONBLOCK);
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    if (inet_pton(AF_INET, ip.UTF8String, &addr.sin_addr) != 1) {
        close(sock);
        return NO;
    }

    int res = connect(sock, (struct sockaddr *)&addr, sizeof(addr));
    if (res == 0) {
        close(sock);
        return YES;
    }
    if (errno != EINPROGRESS) {
        close(sock);
        return NO;
    }

    fd_set writeSet;
    FD_ZERO(&writeSet);
    FD_SET(sock, &writeSet);

    struct timeval tv;
    tv.tv_sec = (long)timeout;
    tv.tv_usec = (int)((timeout - (long)timeout) * 1000000);

    res = select(sock + 1, NULL, &writeSet, NULL, &tv);
    BOOL open = NO;
    if (res > 0) {
        int sockErr = 0;
        socklen_t len = sizeof(sockErr);
        if (getsockopt(sock, SOL_SOCKET, SO_ERROR, &sockErr, &len) == 0 && sockErr == 0) {
            open = YES;
        }
    }

    close(sock);
    return open;
}

@end
