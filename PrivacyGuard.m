#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// PrivacyGuard blocks analytics/tracking requests by host name only.
// It never reads or stores request bodies, user messages, or face data.

static BOOL PGEnabled = YES;
static const NSInteger kPGButtonTag = 0x504755;
static const CGFloat kPGExpandedWidth = 72.0;
static const CGFloat kPGExpandedHeight = 40.0;
static const CGFloat kPGCollapsedWidth = 12.0;
static const CGFloat kPGCollapsedHeight = 64.0;

static BOOL PGHostIsBlocked(NSString *host) {
    if (!PGEnabled || host.length == 0) {
        return NO;
    }
    NSString *lowercaseHost = host.lowercaseString;
    static NSArray<NSString *> *blockedTokens;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockedTokens = @[
            @"analytics", @"tracking", @"tracker", @"sentry", @"firebase",
            @"crashlytics", @"google-analytics", @"googletagmanager",
            @"doubleclick", @"app-measurement", @"mixpanel", @"amplitude",
            @"segment.io", @"segment.com", @"hotjar", @"fullstory",
            @"bugsnag", @"datadog", @"newrelic", @"adjust.com",
            @"appsflyer", @"branch.io", @"onesignal", @"clarity.ms",
            @"bat.bing.com", @"connect.facebook.net", @"graph.facebook.com",
            @"adsystem", @"adservice", @"telemetry"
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
- (void)stopLoading {}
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

@interface PrivacyGuardButtonHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *buttonConstraints;
@property (nonatomic, assign) CGPoint dragStartCenter;
@property (nonatomic, assign) BOOL collapsed;
@property (nonatomic, assign) BOOL collapsedOnLeft;
+ (instancetype)sharedHandler;
- (void)installButton;
@end

@implementation PrivacyGuardButtonHandler
+ (instancetype)sharedHandler {
    static PrivacyGuardButtonHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ handler = [[PrivacyGuardButtonHandler alloc] init]; });
    return handler;
}
- (UIWindow *)keyWindow {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
            if (!fallback && !window.hidden) fallback = window;
        }
    }
    return fallback;
}
- (void)updateButtonAppearance:(UIButton *)button {
    if (self.collapsed) {
        [button setTitle:@"" forState:UIControlStateNormal];
        button.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.9];
        return;
    }
    [button setTitle:PGEnabled ? @"隱私開" : @"隱私關" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.backgroundColor = PGEnabled ? [UIColor.blackColor colorWithAlphaComponent:0.6]
                                       : [UIColor.systemRedColor colorWithAlphaComponent:0.7];
}
- (void)installButton {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [self keyWindow];
        if (!window) return;
        UIView *existing = [window viewWithTag:kPGButtonTag];
        if (existing) {
            [window bringSubviewToFront:existing];
            return;
        }
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = kPGButtonTag;
        button.titleLabel.font = [UIFont systemFontOfSize:15.0];
        button.layer.cornerRadius = 20.0;
        button.layer.zPosition = 2147483647.0;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.delegate = self;
        [button addGestureRecognizer:pan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.delegate = self;
        [tap requireGestureRecognizerToFail:pan];
        [button addGestureRecognizer:tap];
        [self updateButtonAppearance:button];
        [window addSubview:button];
        self.buttonConstraints = @[
            [button.leadingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:16.0],
            [button.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor constant:-96.0],
            [button.widthAnchor constraintEqualToConstant:kPGExpandedWidth],
            [button.heightAnchor constraintEqualToConstant:kPGExpandedHeight]
        ];
        [NSLayoutConstraint activateConstraints:self.buttonConstraints];
        [window bringSubviewToFront:button];
        self.button = button;
    });
}
- (void)collapseButton:(UIButton *)button toLeft:(BOOL)toLeft {
    UIWindow *window = button.window;
    if (!window) return;
    self.collapsed = YES;
    self.collapsedOnLeft = toLeft;
    CGFloat x = toLeft ? 0.0 : CGRectGetWidth(window.bounds) - kPGCollapsedWidth;
    CGFloat y = button.center.y - kPGCollapsedHeight / 2.0;
    y = MIN(MAX(y, window.safeAreaInsets.top), CGRectGetHeight(window.bounds) - window.safeAreaInsets.bottom - kPGCollapsedHeight);
    [self updateButtonAppearance:button];
    [UIView animateWithDuration:0.25 animations:^{
        button.frame = CGRectMake(x, y, kPGCollapsedWidth, kPGCollapsedHeight);
        button.layer.cornerRadius = kPGCollapsedWidth / 2.0;
    }];
}
- (void)expandButton:(UIButton *)button animated:(BOOL)animated {
    UIWindow *window = button.window;
    if (!window) return;
    self.collapsed = NO;
    CGFloat x = self.collapsedOnLeft ? window.safeAreaInsets.left + 4.0
                                     : CGRectGetWidth(window.bounds) - window.safeAreaInsets.right - kPGExpandedWidth - 4.0;
    CGFloat y = button.center.y - kPGExpandedHeight / 2.0;
    y = MIN(MAX(y, window.safeAreaInsets.top), CGRectGetHeight(window.bounds) - window.safeAreaInsets.bottom - kPGExpandedHeight);
    CGRect frame = CGRectMake(x, y, kPGExpandedWidth, kPGExpandedHeight);
    [self updateButtonAppearance:button];
    if (animated) {
        [UIView animateWithDuration:0.25 animations:^{
            button.frame = frame;
            button.layer.cornerRadius = 20.0;
        }];
    } else {
        button.frame = frame;
        button.layer.cornerRadius = 20.0;
    }
}
- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIButton *button = (UIButton *)gesture.view;
    UIWindow *window = button.window;
    if (!button || !window) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (self.buttonConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.buttonConstraints];
            self.buttonConstraints = nil;
        }
        button.translatesAutoresizingMaskIntoConstraints = YES;
        if (self.collapsed) [self expandButton:button animated:NO];
        self.dragStartCenter = button.center;
        [window bringSubviewToFront:button];
    }
    if (gesture.state == UIGestureRecognizerStateChanged || gesture.state == UIGestureRecognizerStateEnded) {
        CGPoint translation = [gesture translationInView:window];
        CGPoint center = CGPointMake(self.dragStartCenter.x + translation.x, self.dragStartCenter.y + translation.y);
        UIEdgeInsets safe = window.safeAreaInsets;
        CGFloat halfW = CGRectGetWidth(button.bounds) / 2.0;
        CGFloat halfH = CGRectGetHeight(button.bounds) / 2.0;
        center.x = MIN(MAX(center.x, safe.left + halfW), CGRectGetWidth(window.bounds) - safe.right - halfW);
        center.y = MIN(MAX(center.y, safe.top + halfH), CGRectGetHeight(window.bounds) - safe.bottom - halfH);
        button.center = center;
    }
    if (gesture.state == UIGestureRecognizerStateEnded) {
        CGFloat leftDistance = CGRectGetMinX(button.frame) - window.safeAreaInsets.left;
        CGFloat rightDistance = CGRectGetWidth(window.bounds) - window.safeAreaInsets.right - CGRectGetMaxX(button.frame);
        if (leftDistance <= 8.0) [self collapseButton:button toLeft:YES];
        else if (rightDistance <= 8.0) [self collapseButton:button toLeft:NO];
    }
}
- (void)handleTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    UIButton *button = (UIButton *)gesture.view;
    if (self.collapsed) {
        [self expandButton:button animated:YES];
        return;
    }
    PGEnabled = !PGEnabled;
    [self updateButtonAppearance:button];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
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
        PGSwizzleClassMethod([NSURLSessionConfiguration class], @selector(defaultSessionConfiguration), @selector(privacyGuard_defaultSessionConfiguration));
        PGSwizzleClassMethod([NSURLSessionConfiguration class], @selector(ephemeralSessionConfiguration), @selector(privacyGuard_ephemeralSessionConfiguration));
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        PrivacyGuardButtonHandler *handler = [PrivacyGuardButtonHandler sharedHandler];
        [handler installButton];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
            [handler installButton];
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
            [handler installButton];
        }];
    });
}
