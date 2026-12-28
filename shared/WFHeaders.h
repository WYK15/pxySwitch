#import <Foundation/Foundation.h>

#ifndef WFHeaders_h
#define WFHeaders_h

@interface WFNetworkScanRecord : NSObject
@property (nonatomic, copy) NSString *ssid;
@end

@interface WFInterface : NSObject
@property (nonatomic, retain) WFNetworkScanRecord *currentNetwork;
@end

@interface WFClient : NSObject
@property (nonatomic, retain) WFInterface *interface;
+ (instancetype)sharedInstance;
@end

@interface WFOperation : NSOperation
@property (nonatomic, strong) NSError *error;
@end

@interface WFSaveSettingsOperation : WFOperation
- (instancetype)initWithSSID:(NSString *)ssid settings:(NSArray *)settings;
- (void)setCurrentNetwork:(BOOL)currentNetwork;
@end

@interface WFSettingsProxy : NSObject
@property (nonatomic, copy) NSString *server;
@property (nonatomic, copy) NSString *port;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *autoConfigureURL;
@property (nonatomic, retain) NSDictionary *items;
@property (assign, nonatomic) BOOL customProxy;
@property (assign, nonatomic) BOOL authenticated;
@property (assign, nonatomic) BOOL autoConfigured;
@property (assign, nonatomic) BOOL autoDiscoveryEnabled;
@property (nonatomic, copy) NSString *password;
@property (getter=isAutomatic, nonatomic, readonly) BOOL automatic;

- (void)setPassword:(NSString *)password;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
+ (NSDictionary *)defaultProxyConfiguration;
@end

#endif /* WFHeaders_h */
