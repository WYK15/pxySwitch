#import <Foundation/Foundation.h>
#import "PXYProxyConfig.h"

NS_ASSUME_NONNULL_BEGIN

@interface PXYProxyScanner : NSObject

@property (nonatomic, assign, readonly, getter=isScanning) BOOL scanning;

- (void)startScanOnPort:(NSInteger)port
               progress:(nullable void (^)(float progress))progressHandler
              foundHost:(nullable void (^)(PXYProxyConfig *config))foundHandler
             completion:(void (^)(NSArray<PXYProxyConfig *> *results, NSString * _Nullable errorMessage))completion;

- (void)cancelScan;

@end

NS_ASSUME_NONNULL_END
