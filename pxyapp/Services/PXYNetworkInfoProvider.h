#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PXYNetworkInfoItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *value;
- (instancetype)initWithTitle:(NSString *)title value:(NSString *)value;
@end

@interface PXYNetworkInfoSection : NSObject
@property (nonatomic, copy) NSString *headerTitle;
@property (nonatomic, copy) NSArray<PXYNetworkInfoItem *> *items;
- (instancetype)initWithHeaderTitle:(NSString *)headerTitle items:(NSArray<PXYNetworkInfoItem *> *)items;
@end

@interface PXYNetworkInfoProvider : NSObject
+ (NSArray<PXYNetworkInfoSection *> *)fetchAllNetworkSections;
@end

NS_ASSUME_NONNULL_END
