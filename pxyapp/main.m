#import <Foundation/Foundation.h>
#import "pxyAppDelegate.h"
#import "Utils/PXYUtil.h"

int main(int argc, char *argv[]) {
    @autoreleasepool {
        PXYChineseWifiFixup();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(pxyAppDelegate.class));
    }
}
