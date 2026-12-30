#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The one server this app talks to. The values are in MTSparkNetwork.m, which tools/spark/configure_network.py writes.
@interface MTSparkNetwork : NSObject

/// The name of the network, as in the message that a person signs. The server has to have the same.
@property (class, nonatomic, readonly) NSString *appName;
/// The host of links to people (https://domain/name). It is in the message that a person signs too.
@property (class, nonatomic, readonly) NSString *domain;
/// The address of the page where a sign-in is approved.
@property (class, nonatomic, readonly) NSString *webUrl;

@property (class, nonatomic, readonly) NSInteger datacenterId;
@property (class, nonatomic, readonly) NSString *serverIp;
@property (class, nonatomic, readonly) uint16_t serverPort;
/// The server's RSA key, PKCS#1 PEM. The app trusts no other server.
@property (class, nonatomic, readonly) NSString *serverPublicKey;

@end

NS_ASSUME_NONNULL_END
