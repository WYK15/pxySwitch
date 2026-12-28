#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PXYProxyConfig : NSObject <NSCopying>

@property (nonatomic, copy) NSString *host;
@property (nonatomic, assign) NSInteger port;
@property (nonatomic, assign) BOOL authEnabled;
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, copy, nullable) NSString *password;
@property (nonatomic, assign) NSTimeInterval lastUsedAt;

- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                 authEnabled:(BOOL)authEnabled
                    username:(nullable NSString *)username
                    password:(nullable NSString *)password;

- (nullable instancetype)initWithDictionary:(NSDictionary *)dict;
- (NSDictionary *)toDictionary;

- (NSString *)endpointString;
- (BOOL)matchesEndpointOfConfig:(nullable PXYProxyConfig *)other;

@end

NS_ASSUME_NONNULL_END
