#import "PXYUtil.h"
#import <arpa/inet.h>

extern void *_CTServerConnectionCreate(CFAllocatorRef, void *, void *);
extern int64_t _CTServerConnectionSetCellularUsagePolicy(CFTypeRef *ct, NSString *identifier, NSDictionary *policies);

void PXYChineseWifiFixup(void) {
    void *conn = _CTServerConnectionCreate(kCFAllocatorDefault, NULL, NULL);
    if (!conn) {
        return;
    }
    _CTServerConnectionSetCellularUsagePolicy(
        conn,
        NSBundle.mainBundle.bundleIdentifier,
        @{
            @"kCTCellularDataUsagePolicy": @"kCTCellularDataUsagePolicyAlwaysAllow",
            @"kCTWiFiDataUsagePolicy": @"kCTCellularDataUsagePolicyAlwaysAllow"
        }
    );
}

NSString *PXYSafeString(NSString * _Nullable str) {
    if (![str isKindOfClass:[NSString class]] || str.length == 0) {
        return @"";
    }
    return str;
}

NSString *PXYNormalizeHost(NSString * _Nullable rawHost) {
    if (![rawHost isKindOfClass:[NSString class]]) {
        return @"";
    }
    NSString *trimmed = [rawHost stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return @"";
    }

    // Strip accidental URL schemes like http:// or https://
    NSRange schemeRange = [trimmed rangeOfString:@"://"];
    if (schemeRange.location != NSNotFound) {
        trimmed = [trimmed substringFromIndex:NSMaxRange(schemeRange)];
    }

    // Strip trailing path if user pasted a full URL
    NSRange slashRange = [trimmed rangeOfString:@"/"];
    if (slashRange.location != NSNotFound) {
        trimmed = [trimmed substringToIndex:slashRange.location];
    }

    // Strip enclosing brackets for IPv6 literal e.g. [::1]
    if ([trimmed hasPrefix:@"["] && [trimmed hasSuffix:@"]"] && trimmed.length > 2) {
        trimmed = [trimmed substringWithRange:NSMakeRange(1, trimmed.length - 2)];
    }

    return trimmed;
}

BOOL PXYIsValidHost(NSString * _Nullable host, NSString * _Nullable * _Nullable errorMessage) {
    NSString *normalized = PXYNormalizeHost(host);
    if (normalized.length == 0) {
        if (errorMessage) *errorMessage = @"请输入代理服务器域名或 IP 地址";
        return NO;
    }
    if (normalized.length > 253) {
        if (errorMessage) *errorMessage = @"域名长度超出限制";
        return NO;
    }

    // 1. Check IPv4
    struct in_addr ipv4Addr;
    if (inet_pton(AF_INET, normalized.UTF8String, &ipv4Addr) == 1) {
        return YES;
    }

    // 2. Check IPv6
    struct in6_addr ipv6Addr;
    if (inet_pton(AF_INET6, normalized.UTF8String, &ipv6Addr) == 1) {
        return YES;
    }

    // 3. Check hostname / domain name (RFC 1123, allows localhost, .local, subdomains)
    if ([normalized hasPrefix:@"."] || [normalized hasSuffix:@"."]) {
        if (errorMessage) *errorMessage = @"域名格式不正确";
        return NO;
    }

    NSArray<NSString *> *labels = [normalized componentsSeparatedByString:@"."];
    // Reject all-numeric dotted strings that failed inet_pton (e.g. 999.1.2.3)
    NSCharacterSet *digitsAndDots = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."];
    if ([normalized rangeOfCharacterFromSet:digitsAndDots.invertedSet].location == NSNotFound) {
        if (errorMessage) *errorMessage = @"IPv4 地址格式无效";
        return NO;
    }

    NSCharacterSet *allowedLabelChars = [NSCharacterSet characterSetWithCharactersInString:
                                         @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"];
    for (NSString *label in labels) {
        if (label.length == 0 || label.length > 63) {
            if (errorMessage) *errorMessage = @"域名格式不正确";
            return NO;
        }
        if ([label hasPrefix:@"-"] || [label hasSuffix:@"-"]) {
            if (errorMessage) *errorMessage = @"域名标签不能以连字符开头或结尾";
            return NO;
        }
        if ([label rangeOfCharacterFromSet:allowedLabelChars.invertedSet].location != NSNotFound) {
            if (errorMessage) *errorMessage = @"域名包含非法字符";
            return NO;
        }
    }

    return YES;
}

BOOL PXYIsValidPort(NSInteger port) {
    return port >= 1 && port <= 65535;
}

void PXYNotifyHaptic(UINotificationFeedbackType type) {
    UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
    [gen prepare];
    [gen notificationOccurred:type];
}

void PXYImpactHaptic(UIImpactFeedbackStyle style) {
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
    [gen prepare];
    [gen impactOccurred];
}

void PXYShowToast(UIView *containerView, NSString *message, BOOL isError) {
    if (!containerView || message.length == 0) {
        return;
    }
    static NSInteger const kToastTag = 987654;
    UIView *existing = [containerView viewWithTag:kToastTag];
    [existing removeFromSuperview];

    UIView *pill = [[UIView alloc] init];
    pill.tag = kToastTag;
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = isError
        ? [UIColor colorWithRed:0.85 green:0.20 blue:0.20 alpha:0.95]
        : [UIColor colorWithWhite:0.12 alpha:0.92];
    pill.layer.cornerRadius = 18;
    pill.layer.shadowColor = [UIColor blackColor].CGColor;
    pill.layer.shadowOpacity = 0.18;
    pill.layer.shadowRadius = 10;
    pill.layer.shadowOffset = CGSizeMake(0, 4);
    pill.alpha = 0.0;

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = message;
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.numberOfLines = 2;
    label.textAlignment = NSTextAlignmentCenter;

    [pill addSubview:label];
    [containerView addSubview:pill];

    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:pill.topAnchor constant:10],
        [label.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-10],
        [label.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:16],
        [label.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-16],

        [pill.centerXAnchor constraintEqualToAnchor:containerView.centerXAnchor],
        [pill.bottomAnchor constraintEqualToAnchor:containerView.safeAreaLayoutGuide.bottomAnchor constant:-20],
        [pill.widthAnchor constraintLessThanOrEqualToAnchor:containerView.widthAnchor constant:-48]
    ]];

    pill.transform = CGAffineTransformMakeTranslation(0, 12);
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        pill.alpha = 1.0;
        pill.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.25 delay:2.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            pill.alpha = 0.0;
            pill.transform = CGAffineTransformMakeTranslation(0, 8);
        } completion:^(BOOL done) {
            [pill removeFromSuperview];
        }];
    }];
}
