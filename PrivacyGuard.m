#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// PrivacyGuard blocks analytics/tracking requests by host name only.
// It never reads or stores request bodies, user messages, or face data.
// Login / auth endpoints are whitelisted FIRST and are never blocked,
// even when their host also matches a tracking token (e.g. Firebase Auth,
// Facebook Login via graph.facebook.com / connect.facebook.net).

static BOOL PGEnabled = YES;
static const NSInteger kPGButtonTag = 0x504755;
static const CGFloat kPGExpandedWidth = 72.0;
static const CGFloat kPGExpandedHeight = 40.0;
static const CGFloat kPGCollapsedWidth = 12.0;
static const CGFloat kPGCollapsedHeight = 64.0;
// Process-wide singletons: the button is added exactly once, no matter how
// many windows become key / how often the app becomes active.
static __weak UIButton *PGSharedButton = nil;
static BOOL PGInstallingButton = NO;

static BOOL PGHostMatchesDomain(NSString *host, NSString *domain) {
    return [host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]];
}

static BOOL PGHostIsWhitelisted(NSString *lowercaseHost) {
    static NSArray<NSString *> *whitelistedDomains;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        whitelistedDomains = @[
            // Apple / Google / Microsoft sign-in
            @"appleid.apple.com", @"idmsa.apple.com", @"gsa.apple.com",
            @"accounts.google.com", @"oauth2.googleapis.com",
            @"www.googleapis.com", @"login.microsoftonline.com",
            @"login.live.com", @"account.microsoft.com",
            // Firebase Auth (host contains the blocked token "firebase")
            @"identitytoolkit.googleapis.com", @"securetoken.googleapis.com",
            @"firebaseapp.com", @"firebaseio.com",
            // Facebook / Instagram login (graph/connect were blocked)
            @"facebook.com", @"facebook.net", @"instagram.com",
            // Other common social / messaging logins
            @"twitter.com", @"x.com", @"line.me", @"naver.com",
            @"kakao.com", @"github.com", @"gitlab.com",
            @"auth0.com", @"okta.com", @"onelogin.com", @"pingidentity.com",
            @"amazon.com", @"paypal.com", @"discord.com", @"telegram.org",
            @"wechat.com", @"qq.com", @"weibo.com", @"alipay.com"
        ];
    });
    for (NSString *domain in whitelistedDomains) {
        if (PGHostMatchesDomain(lowercaseHost, domain)) return YES;
    }
    // Generic login subdomains of any service: login.*, auth.*, accounts.*,
    // oauth.*, sso.*, signin.*, passport.* ...
    NSArray<NSString *> *labels = [lowercaseHost componentsSeparatedByString:@"."];
    static NSSet<NSString *> *loginLabels;
    static dispatch_once_t labelOnceToken;
    dispatch_once(&labelOnceToken, ^{
        loginLabels = [NSSet setWithArray:@[@"login", @"auth", @"oauth", @"oauth2",
                                            @"accounts", @"account", @"signin", @"sign-in",
                                            @"sso", @"passport", @"identity", @"idp",
                                            @"openid", @"saml", @"oidc"]];
    });
    for (NSString *label in labels) {
        if ([loginLabels containsObject:label]) return YES;
    }
    return NO;
}

static BOOL PGRequestIsWhitelisted(NSURLRequest *request) {
    NSString *host = request.URL.host.lowercaseString;
    if (host.length == 0) return NO;
    if (PGHostIsWhitelisted(host)) return YES;
    // Login endpoints on an otherwise-tracked host, identified by path.
    NSString *path = request.URL.path.lowercaseString ?: @"";
    static NSArray<NSString *> *loginPaths;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        loginPaths = @[@"/login", @"/signin", @"/sign-in", @"/oauth", @"/auth/",
                       @"/authorize", @"/token", @"/sso", @"/openid", @"/saml",
                       @"/accounts/", @"/identitytoolkit", @"/securetoken"];
    });
    for (NSString *loginPath in loginPaths) {
        if ([path containsString:loginPath]) return YES;
    }
    return NO;
}

static BOOL PGHostIsBlocked(NSString *host) {
    if (!PGEnabled || host.length == 0) return NO;
    NSString *lowercaseHost = host.lowercaseString;
    if (PGHostIsWhitelisted(lowercaseHost)) return NO;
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
        if ([lowercaseHost containsString:token]) return YES;
    }
    return NO;
}

@interface PrivacyGuardURLProtocol : NSURLProtocol
@end

@implementation PrivacyGuardURLProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    // Whitelist wins: never intercept a login/auth request.
    if (PGRequestIsWhitelisted(request)) return NO;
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
@property (nonatomic, weak) UIButton *button;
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
- (NSArray<UIWindow *> *)allWindows {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    return windows;
}
- (UIWindow *)keyWindow {
    UIWindow *fallback = nil;
    for (UIWindow *window in [self allWindows]) {
        if (window.isKeyWindow) return window;
        if (!fallback && !window.hidden) fallback = window;
    }
    return fallback;
}
- (void)collectViewsFrom:(UIView *)view into:(NSMutableArray<UIView *> *)result {
    [result addObject:view];
    for (UIView *subview in view.subviews) [self collectViewsFrom:subview into:result];
}
// Finds our button in ANY window (not just the key window, which is how a
// second button used to appear when the key window changed) and removes
// any duplicates beyond the first.
- (UIButton *)existingButtonRemovingDuplicates {
    if (PGSharedButton && PGSharedButton.window) return PGSharedButton;
    UIButton *found = nil;
    for (UIWindow *window in [self allWindows]) {
        NSMutableArray<UIView *> *views = [NSMutableArray array];
        [self collectViewsFrom:window into:views];
        for (UIView *view in views) {
            if (view.tag == kPGButtonTag && [view isKindOfClass:[UIButton class]]) {
                if (!found) found = (UIButton *)view;
                else [view removeFromSuperview];
            }
        }
    }
    PGSharedButton = found;
    return found;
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
        if (PGInstallingButton) return;
        PGInstallingButton = YES;
        UIButton *existing = [self existingButtonRemovingDuplicates];
        if (existing) {
            self.button = existing;
            [existing.window bringSubviewToFront:existing];
            PGInstallingButton = NO;
            return;
        }
        UIWindow *window = [self keyWindow];
        if (!window) {
            PGInstallingButton = NO;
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
        PGSharedButton = button;
        PGInstallingButton = NO;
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
    // Registration, swizzling AND observer setup happen exactly once.
    // (Observers used to be re-added on every run, piling up install calls.)
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [NSURLProtocol registerClass:[PrivacyGuardURLProtocol class]];
        PGSwizzleClassMethod([NSURLSessionConfiguration class], @selector(defaultSessionConfiguration), @selector(privacyGuard_defaultSessionConfiguration));
        PGSwizzleClassMethod([NSURLSessionConfiguration class], @selector(ephemeralSessionConfiguration), @selector(privacyGuard_ephemeralSessionConfiguration));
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
    });
}

// PG_FACE_BLOCK_MARKER

// ---- Face-detection blocking -------------------------------------------
// Returns empty results for face detection so nothing face-derived can be
// analysed or uploaded. The video stream itself is never touched: capture
// sessions, sample buffers and previews keep working as before.
#import <Vision/Vision.h>
#import <CoreImage/CoreImage.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>

static BOOL PGIsFaceRequest(id request) {
    return [request isKindOfClass:[VNDetectFaceRectanglesRequest class]] ||
           [request isKindOfClass:[VNDetectFaceLandmarksRequest class]] ||
           [request isKindOfClass:[VNDetectFaceCaptureQualityRequest class]];
}
static NSArray *PGNonFaceRequests(NSArray *requests) {
    if (!PGEnabled) return requests;
    NSMutableArray *kept = [NSMutableArray array];
    for (id request in requests) {
        if (!PGIsFaceRequest(request)) [kept addObject:request];
    }
    return kept;
}
// Safe swizzle that never mutates a superclass method shared by siblings.
static void PGSwizzleInstanceMethod(Class cls, SEL originalSelector, SEL swizzledSelector) {
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (!originalMethod || !swizzledMethod) return;
    BOOL added = class_addMethod(cls, originalSelector,
                                 method_getImplementation(swizzledMethod),
                                 method_getTypeEncoding(swizzledMethod));
    if (added) {
        class_replaceMethod(cls, swizzledSelector,
                            method_getImplementation(originalMethod),
                            method_getTypeEncoding(originalMethod));
    } else {
        method_exchangeImplementations(originalMethod, swizzledMethod);
    }
}

// Vision: face requests are dropped before they run, and their results
// getter always reports an empty array while PrivacyGuard is on.
@interface VNDetectFaceRectanglesRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results;
@end
@implementation VNDetectFaceRectanglesRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results { return PGEnabled ? @[] : [self privacyGuard_results]; }
@end
@interface VNDetectFaceLandmarksRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results;
@end
@implementation VNDetectFaceLandmarksRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results { return PGEnabled ? @[] : [self privacyGuard_results]; }
@end
@interface VNDetectFaceCaptureQualityRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results;
@end
@implementation VNDetectFaceCaptureQualityRequest (PrivacyGuard)
- (NSArray *)privacyGuard_results { return PGEnabled ? @[] : [self privacyGuard_results]; }
@end

@interface VNImageRequestHandler (PrivacyGuard)
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error;
@end
@implementation VNImageRequestHandler (PrivacyGuard)
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    if (kept.count == 0) return YES;
    return [self privacyGuard_performRequests:kept error:error];
}
@end

@interface VNSequenceRequestHandler (PrivacyGuard)
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL error:(NSError **)error;
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
@end
@implementation VNSequenceRequestHandler (PrivacyGuard)
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCVPixelBuffer:pixelBuffer error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCVPixelBuffer:pixelBuffer orientation:orientation error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCGImage:image error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCGImage:image orientation:orientation error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCIImage:image error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onCIImage:image orientation:orientation error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onImageData:imageData error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onImageData:imageData orientation:orientation error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onImageURL:imageURL error:error];
}
- (BOOL)privacyGuard_performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    NSArray *kept = PGNonFaceRequests(requests);
    return kept.count == 0 ? YES : [self privacyGuard_performRequests:kept onImageURL:imageURL orientation:orientation error:error];
}
@end

// CoreImage: a face CIDetector reports no features. Other detector types
// (rectangle, QR code, text) are left alone.
@interface CIDetector (PrivacyGuard)
- (NSArray<CIFeature *> *)privacyGuard_featuresInImage:(CIImage *)image;
- (NSArray<CIFeature *> *)privacyGuard_featuresInImage:(CIImage *)image options:(NSDictionary<NSString *, id> *)options;
@end
@implementation CIDetector (PrivacyGuard)
- (BOOL)privacyGuard_isFaceDetector {
    return PGEnabled && [self.detectorType isEqualToString:CIDetectorTypeFace];
}
- (NSArray<CIFeature *> *)privacyGuard_featuresInImage:(CIImage *)image {
    return [self privacyGuard_isFaceDetector] ? @[] : [self privacyGuard_featuresInImage:image];
}
- (NSArray<CIFeature *> *)privacyGuard_featuresInImage:(CIImage *)image options:(NSDictionary<NSString *, id> *)options {
    return [self privacyGuard_isFaceDetector] ? @[] : [self privacyGuard_featuresInImage:image options:options];
}
@end

// AVFoundation: the face metadata type can never be enabled, so the
// delegate never receives AVMetadataFaceObjects. Other metadata types
// (QR/barcodes etc.) and the video output itself are untouched.
@interface AVCaptureMetadataOutput (PrivacyGuard)
- (NSArray<AVMetadataObjectType> *)privacyGuard_availableMetadataObjectTypes;
- (NSArray<AVMetadataObjectType> *)privacyGuard_metadataObjectTypes;
- (void)privacyGuard_setMetadataObjectTypes:(NSArray<AVMetadataObjectType> *)types;
@end
@implementation AVCaptureMetadataOutput (PrivacyGuard)
- (NSArray<AVMetadataObjectType> *)privacyGuard_withoutFace:(NSArray<AVMetadataObjectType> *)types {
    if (!PGEnabled) return types;
    NSMutableArray *kept = [NSMutableArray array];
    for (AVMetadataObjectType type in types) {
        if (![type isEqualToString:AVMetadataObjectTypeFace]) [kept addObject:type];
    }
    return kept;
}
- (NSArray<AVMetadataObjectType> *)privacyGuard_availableMetadataObjectTypes {
    return [self privacyGuard_withoutFace:[self privacyGuard_availableMetadataObjectTypes]];
}
- (NSArray<AVMetadataObjectType> *)privacyGuard_metadataObjectTypes {
    return [self privacyGuard_withoutFace:[self privacyGuard_metadataObjectTypes]];
}
- (void)privacyGuard_setMetadataObjectTypes:(NSArray<AVMetadataObjectType> *)types {
    [self privacyGuard_setMetadataObjectTypes:[self privacyGuard_withoutFace:types]];
}
@end

static void PGInstallFaceDetectionHooks(void) {
    PGSwizzleInstanceMethod([VNDetectFaceRectanglesRequest class], @selector(results), @selector(privacyGuard_results));
    PGSwizzleInstanceMethod([VNDetectFaceLandmarksRequest class], @selector(results), @selector(privacyGuard_results));
    PGSwizzleInstanceMethod([VNDetectFaceCaptureQualityRequest class], @selector(results), @selector(privacyGuard_results));
    PGSwizzleInstanceMethod([VNImageRequestHandler class], @selector(performRequests:error:), @selector(privacyGuard_performRequests:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCVPixelBuffer:error:), @selector(privacyGuard_performRequests:onCVPixelBuffer:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCVPixelBuffer:orientation:error:), @selector(privacyGuard_performRequests:onCVPixelBuffer:orientation:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCGImage:error:), @selector(privacyGuard_performRequests:onCGImage:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCGImage:orientation:error:), @selector(privacyGuard_performRequests:onCGImage:orientation:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCIImage:error:), @selector(privacyGuard_performRequests:onCIImage:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onCIImage:orientation:error:), @selector(privacyGuard_performRequests:onCIImage:orientation:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onImageData:error:), @selector(privacyGuard_performRequests:onImageData:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onImageData:orientation:error:), @selector(privacyGuard_performRequests:onImageData:orientation:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onImageURL:error:), @selector(privacyGuard_performRequests:onImageURL:error:));
    PGSwizzleInstanceMethod([VNSequenceRequestHandler class], @selector(performRequests:onImageURL:orientation:error:), @selector(privacyGuard_performRequests:onImageURL:orientation:error:));
    PGSwizzleInstanceMethod([CIDetector class], @selector(featuresInImage:), @selector(privacyGuard_featuresInImage:));
    PGSwizzleInstanceMethod([CIDetector class], @selector(featuresInImage:options:), @selector(privacyGuard_featuresInImage:options:));
    PGSwizzleInstanceMethod([AVCaptureMetadataOutput class], @selector(availableMetadataObjectTypes), @selector(privacyGuard_availableMetadataObjectTypes));
    PGSwizzleInstanceMethod([AVCaptureMetadataOutput class], @selector(metadataObjectTypes), @selector(privacyGuard_metadataObjectTypes));
    PGSwizzleInstanceMethod([AVCaptureMetadataOutput class], @selector(setMetadataObjectTypes:), @selector(privacyGuard_setMetadataObjectTypes:));
}

__attribute__((constructor))
static void PrivacyGuardFaceDetectionInitialize(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ PGInstallFaceDetectionHooks(); });
}
