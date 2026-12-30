#import <MtProtoKit/MTSparkNetwork.h>

// Written by tools/spark/configure_network.py from what `sparkd key` prints. As it is here, the app reaches no server.

@implementation MTSparkNetwork

+ (NSString *)appName {
    return @"SparkChat";
}

+ (NSString *)domain {
    return @"chat.example.org";
}

+ (NSString *)webUrl {
    return @"https://chat.example.org";
}

+ (NSInteger)datacenterId {
    return 2;
}

+ (NSString *)serverIp {
    return @"127.0.0.1";
}

+ (uint16_t)serverPort {
    return 10443;
}

+ (NSString *)serverPublicKey {
    return @"";
}

@end
