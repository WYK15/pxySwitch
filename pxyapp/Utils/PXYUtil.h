#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// https://github.com/opa334/TrollStore/commit/252d489ba3f0eb30a0dab8108ea92e2170d1fb45
void PXYChineseWifiFixup(void);

NSString *PXYSafeString(NSString * _Nullable str);
NSString *PXYNormalizeHost(NSString * _Nullable rawHost);
BOOL PXYIsValidHost(NSString * _Nullable host, NSString * _Nullable * _Nullable errorMessage);
BOOL PXYIsValidPort(NSInteger port);

void PXYNotifyHaptic(UINotificationFeedbackType type);
void PXYImpactHaptic(UIImpactFeedbackStyle style);
void PXYShowToast(UIView *containerView, NSString *message, BOOL isError);

NS_ASSUME_NONNULL_END
