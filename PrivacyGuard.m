#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// PrivacyGuard blocks analytics/tracking requests by host name only.
// It never reads or stores request bodies, user messages, or face data.

static BOOL PGHostIsBlocked(NSString *host) {
    if (host.length == 0) {
        return NO;
    }
    NSString *lowercaseHost = host.lowercaseString;
    static NSArray<NSString *> *blockedTokens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockedTokens = @[
            @"analytics",
            @"tracking",
            @"tracker",
            @"sentry",
            @"firebase",
            @"crashlytics",
            @"google-analytics",
            @"googletagmanager",
            @"doubleclick",
            @"app-measurement",
            @"mixpanel",
            @"amplitude",
            @"segment.io",
            @"segment.com",
            @"hotjar",
            @"fullstory",
            @"bugsnag",
            @"datadog",
            @"newrelic",
            @"adjust.com",
            @"appsflyer",
            @"branch.io",
            @"onesignal",
            @"clarity.ms",
            @"bat.bing.com",
            @"connect.facebook.net",
            @"graph.facebook.com",
            @"adsystem",
            @"adservice",
            @"telemetry"
        ];
    });
    for (NSString *token in blockedTokens) {
        if ([lowercaseHost containsString:token]) {
            return YES;
        }
    }
    return NO;
}

@interface PrivacyGuardURLProtocol : NSURLProtocol
@end

@implementation PrivacyGuardURLProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return PGHostIsBlocked(request.URL.host);
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    NSError *error = [NSError errorWithDomain:NSURLErrorDomain
                                         code:NSURLErrorCancelled
                                     userInfo:@{NSLocalizedDescriptionKey: @"Blocked by PrivacyGuard"}];
    [self.client URLProtocol:self didFailWithError:error];
}

- (void)stopLoading {
}

@end

@interface NSURLSessionConfiguration (PrivacyGuard)
+ (NSURLSessionConfiguration *)privacyGuard_defaultSessionConfiguration;
+ (NSURLSessionConfiguration *)privacyGuard_ephemeralSessionConfiguration;
@end

@implementation NSURLSessionConfiguration (PrivacyGuard)

+ (NSURLSessionConfiguration *)privacyGuard_defaultSessionConfiguration {
    NSURLSessionConfiguration *configuration = [self privacyGuard_defaultSessionConfiguration];
    NSMutableArray *protocolClasses = [configuration.protocolClasses mutableCopy] ?: [NSMutableArray array];
    if (![protocolClasses containsObject:[PrivacyGuardURLProtocol class]]) {
        [protocolClasses insertObject:[PrivacyGuardURLProtocol class] atIndex:0];
        configuration.protocolClasses = protocolClasses;
    }
    return configuration;
}

+ (NSURLSessionConfiguration *)privacyGuard_ephemeralSessionConfiguration {
    NSURLSessionConfiguration *configuration = [self privacyGuard_ephemeralSessionConfiguration];
    NSMutableArray *protocolClasses = [configuration.protocolClasses mutableCopy] ?: [NSMutableArray array];
    if (![protocolClasses containsObject:[PrivacyGuardURLProtocol class]]) {
        [protocolClasses insertObject:[PrivacyGuardURLProtocol class] atIndex:0];
        configuration.protocolClasses = protocolClasses;
    }
    return configuration;
}

@end

static void PGSwizzleClassMethod(Class cls, SEL originalSelector, SEL swizzledSelector) {
    Method originalMethod = class_getClassMethod(cls, originalSelector);
    Method swizzledMethod = class_getClassMethod(cls, swizzledSelector);
    if (originalMethod && swizzledMethod) {
        method_exchangeImplementations(originalMethod, swizzledMethod);
    }
}

__attribute__((constructor))
static void PrivacyGuardInitialize(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [NSURLProtocol registerClass:[PrivacyGuardURLProtocol class]];
        PGSwizzleClassMethod([NSURLSessionConfiguration class],
                             @selector(defaultSessionConfiguration),
                             @selector(privacyGuard_defaultSessionConfiguration));
        PGSwizzleClassMethod([NSURLSessionConfiguration class],
                             @selector(ephemeralSessionConfiguration),
                             @selector(privacyGuard_ephemeralSessionConfiguration));
    });
}
