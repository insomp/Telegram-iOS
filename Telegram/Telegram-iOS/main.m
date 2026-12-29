#import <UIKit/UIKit.h>

int main(int argc, char *argv[]) {
    @autoreleasepool {
#if INDEPENDENT_BACKEND
        return UIApplicationMain(argc, argv, nil, @"AppDelegate");
#else
        return UIApplicationMain(argc, argv, @"Application", @"AppDelegate");
#endif
    }
}
