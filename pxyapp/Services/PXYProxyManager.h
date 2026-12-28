#import <Foundation/Foundation.h>
#import "PXYProxyConfig.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^PXYProxyActionCompletion)(BOOL success, NSString * _Nullable message);

@interface PXYProxyManager : NSObject

+ (instancetype)sharedManager;

- (nullable NSString *)currentWiFiSSID;
- (nullable PXYProxyConfig *)currentSystemProxy;

- (void)applyProxy:(PXYProxyConfig *)config completion:(PXYProxyActionCompletion)completion;
- (void)clearProxyWithCompletion:(PXYProxyActionCompletion)completion;

// Persistence for saved / recent proxy configs
- (NSArray<PXYProxyConfig *> *)savedProxies;
- (void)saveOrUpdateProxy:(PXYProxyConfig *)config;
- (void)removeProxyAtIndex:(NSUInteger)index;

@property (nonatomic, assign) NSInteger lastScanPort;

@end

NS_ASSUME_NONNULL_END
