#import "pxyProxyServiceScanner.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <ifaddrs.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>

@implementation ProxyServiceScanner

+ (void)scanProxyServicesOnPort:(NSInteger)port completion:(void (^)(NSArray<NSString *> *services))completion {
    dispatch_queue_t scanQue = dispatch_queue_create("scan", DISPATCH_QUEUE_CONCURRENT);
    dispatch_group_t scanGroup = dispatch_group_create();
    
    NSMutableArray *services = [NSMutableArray array];
    NSString *ipaddr = [self getLocalIPAddressForCurrentWiFi];
    NSString *subnetMask = [self getSubnetMaskForCurrentWiFi];

    // 计算网络地址和广播地址
    uint32_t ipAddress = [self ipAddressToUInt32:ipaddr];
    uint32_t mask = [self ipAddressToUInt32:subnetMask];
    uint32_t networkAddress = ipAddress & mask;
    uint32_t broadcastAddress = networkAddress | (~mask);

    // 限制扫描范围 - 只扫描常用网段，避免大范围扫描
    uint32_t maxScanRange = 50; // 最多扫描50个IP地址
    uint32_t scanStart = networkAddress + 1;
    uint32_t scanEnd = MIN(broadcastAddress - 1, scanStart + maxScanRange);
    
    // 如果网络太大，只扫描当前IP附近的地址
    if (broadcastAddress - networkAddress > maxScanRange * 2) {
        uint32_t currentHost = ipAddress & (~mask);
        scanStart = MAX(networkAddress + 1, networkAddress + (currentHost > maxScanRange/2 ? currentHost - maxScanRange/2 : 1));
        scanEnd = MIN(broadcastAddress - 1, scanStart + maxScanRange);
    }

    // 并行扫描优化 - 使用更高并发
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(20); // 限制并发数
    
    for (uint32_t currentIP = scanStart; currentIP <= scanEnd; currentIP++) {
        NSString *ip = [self uint32ToIPAddress:currentIP];
        
        dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
        dispatch_group_async(scanGroup, scanQue, ^{
            @try {
                BOOL canReach = [self checkProxyAtIP:ip port:port timeout:0.1]; // 减少超时时间
                if (canReach) {
                    @synchronized (services) {
                        [services addObject:[ip stringByAppendingFormat:@":%ld", port]];
                    }
                }
            } @finally {
                dispatch_semaphore_signal(semaphore);
            }
        });
    }

    // 扫描完成后回调
    dispatch_group_notify(scanGroup, dispatch_get_main_queue(), ^{
        completion(services);
    });
}

+ (NSString*) getLocalIPAddressForCurrentWiFi {
    NSString *address = @"error";
    struct ifaddrs *interfaces = NULL;
    struct ifaddrs *temp_addr = NULL;
    int success = 0;
    
    // retrieve the current interfaces - returns 0 on success
    success = getifaddrs(&interfaces);
    if (success == 0) {
        // Loop through linked list of interfaces
        temp_addr = interfaces;
        while (temp_addr != NULL) {
            if (temp_addr->ifa_addr->sa_family == AF_INET) {
                // Check if interface is en0 which is the wifi connection on the iPhone
                if ([[NSString stringWithUTF8String:temp_addr->ifa_name] isEqualToString:@"en0"]) {
                    address = [NSString stringWithUTF8String:inet_ntoa(((struct sockaddr_in *)temp_addr->ifa_addr)->sin_addr)];
                }
            }
            temp_addr = temp_addr->ifa_next;
        }
    }
    
    freeifaddrs(interfaces);
    return address;
}

+ (NSString*) getSubnetMaskForCurrentWiFi {
    NSString *subnetMask = @"255.255.255.0"; // 默认子网掩码
    struct ifaddrs *interfaces = NULL;
    struct ifaddrs *temp_addr = NULL;
    int success = 0;
    
    success = getifaddrs(&interfaces);
    if (success == 0) {
        temp_addr = interfaces;
        while (temp_addr != NULL) {
            if (temp_addr->ifa_addr->sa_family == AF_INET) {
                if ([[NSString stringWithUTF8String:temp_addr->ifa_name] isEqualToString:@"en0"]) {
                    subnetMask = [NSString stringWithUTF8String:inet_ntoa(((struct sockaddr_in *)temp_addr->ifa_netmask)->sin_addr)];
                }
            }
            temp_addr = temp_addr->ifa_next;
        }
    }
    
    freeifaddrs(interfaces);
    return subnetMask;
}

+ (uint32_t)ipAddressToUInt32:(NSString *)ipAddress {
    NSArray *components = [ipAddress componentsSeparatedByString:@"."];
    if (components.count != 4) return 0;
    
    uint32_t result = 0;
    for (int i = 0; i < 4; i++) {
        result |= ([components[i] integerValue] & 0xFF) << (24 - (i * 8));
    }
    return result;
}

+ (NSString *)uint32ToIPAddress:(uint32_t)ipAddress {
    NSMutableString *result = [NSMutableString string];
    
    for (int i = 0; i < 4; i++) {
        uint8_t octet = (ipAddress >> (24 - (i * 8))) & 0xFF;
        [result appendFormat:@"%@%hhu", i > 0 ? @"." : @"", octet];
    }
    
    return result;
}

+ (BOOL)checkProxyAtIP:(NSString *)ip port:(int)port {
    return [self checkProxyAtIP:ip port:port timeout:0.2]; // 默认200ms超时
}

+ (BOOL)checkProxyAtIP:(NSString *)ip port:(int)port timeout:(NSTimeInterval)timeout {
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) {
        return NO;
    }

    // 设置为非阻塞模式
    int flags = fcntl(sock, F_GETFL, 0);
    fcntl(sock, F_SETFL, flags | O_NONBLOCK);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = inet_addr([ip UTF8String]);

    // 尝试连接
    int error = connect(sock, (struct sockaddr *)&addr, sizeof(addr));
    if (error == 0) {
        close(sock);
        return YES;
    }

    if (errno != EINPROGRESS) {
        close(sock);
        return NO;
    }

    // 使用select等待连接完成
    fd_set writeSet;
    FD_ZERO(&writeSet);
    FD_SET(sock, &writeSet);

    struct timeval tv;
    tv.tv_sec = (long)timeout;
    tv.tv_usec = (long)((timeout - (long)timeout) * 1000000);

    error = select(sock + 1, NULL, &writeSet, NULL, &tv);
    
    if (error == 1) {
        int sockoptError = 0;
        socklen_t len = sizeof(sockoptError);
        getsockopt(sock, SOL_SOCKET, SO_ERROR, &sockoptError, &len);
        
        if (sockoptError == 0) {
            NSLog(@"🔓 Found open port at %@:%d", ip, port);
            close(sock);
            return YES;
        }
    }

    close(sock);
    return NO;
}

@end
