#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// PrivacyGuard-v3 (anti-collection): v2 features plus speech-recognition, // third-party text/voice collection, and local photo-save blocking. // Speech/Photos classes are looked up at runtime only; those frameworks // are NOT linked, so loading never fails when they are absent. // PrivacyGuard blocks analytics/tracking requests by host name only.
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
            @"adsystem", @"adservice", @"telemetry", @"speech", @"transcribe", @"transcription", @"asr", @"stt", @"moderation", @"content-analysis", @"contentanalysis", @"content_analysis", @"content-moderation", @"text-analysis", @"sentiment", @"whisper", @"deepgram", @"assemblyai", @"speechmatics", @"rev.ai", @"otter.ai", @"fireflies", @"sonix", @"trint", @"descript", @"cognitiveservices", @"speech.googleapis", @"texttospeech", @"text-to-speech", @"voice-recognition", @"voicerecognition", @"dictation", @"nlp", @"natural-language", @"language-understanding", @"sightengine", @"hive-moderation", @"perspectiveapi", @"commentanalyzer", @"clarifai", @"everypixel"
        ];
    });
    for (NSString *token in blockedTokens) {
        if ([lowercaseHost containsString:token]) return YES;
    }
    return NO;
}

/* PrivacyGuard-v3 anti-collection hooks. Speech and Photos frameworks are never linked or imported: classes are resolved with NSClassFromString at runtime (retried when the app becomes active, in case they load late), so a missing framework cannot break dylib loading. No other hooks. */ extern void *dlsym(void *, const char *); extern id objc_msgSend(id, SEL, ...); static NSError *PGBlockedError(NSString *what){ return [NSError errorWithDomain:@"PrivacyGuard" code:3 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@ blocked by PrivacyGuard-v3", what]}]; } static IMP PGOrigSpeechAuthStatus=NULL; static IMP PGOrigSpeechRequestAuth=NULL; static IMP PGOrigSpeechTaskResult=NULL; static IMP PGOrigSpeechTaskDelegate=NULL; static IMP PGOrigSpeechOnDevice=NULL; static IMP PGOrigPhotoPerformChanges=NULL; static IMP PGOrigPhotoPerformChangesAndWait=NULL; static NSInteger PG_SpeechAuthorizationStatus(id self, SEL _cmd){ if(!PGEnabled && PGOrigSpeechAuthStatus) return ((NSInteger (*)(id, SEL))PGOrigSpeechAuthStatus)(self, _cmd); return 1; } static void PG_SpeechRequestAuthorization(id self, SEL _cmd, void (^handler)(NSInteger)){ if(!PGEnabled && PGOrigSpeechRequestAuth){ ((void (*)(id, SEL, void (^)(NSInteger)))PGOrigSpeechRequestAuth)(self, _cmd, handler); return; } if(handler) handler(1); } static id PG_SpeechRecognitionTaskResult(id self, SEL _cmd, id request, void (^handler)(id, NSError *)){ if(!PGEnabled && PGOrigSpeechTaskResult) return ((id (*)(id, SEL, id, void (^)(id, NSError *)))PGOrigSpeechTaskResult)(self, _cmd, request, handler); if(handler) handler(nil, PGBlockedError(@"Speech recognition")); return nil; } static id PG_SpeechRecognitionTaskDelegate(id self, SEL _cmd, id request, id delegate){ if(!PGEnabled && PGOrigSpeechTaskDelegate) return ((id (*)(id, SEL, id, id))PGOrigSpeechTaskDelegate)(self, _cmd, request, delegate); SEL s=NSSelectorFromString(@"speechRecognitionTask:didFinishSuccessfully:"); if(delegate && [delegate respondsToSelector:s]){ ((void (*)(id, SEL, id, BOOL))objc_msgSend)(delegate, s, nil, NO); } return nil; } static BOOL PG_SpeechSupportsOnDevice(id self, SEL _cmd){ if(!PGEnabled && PGOrigSpeechOnDevice) return ((BOOL (*)(id, SEL))PGOrigSpeechOnDevice)(self, _cmd); return NO; } static void PG_PhotoPerformChanges(id self, SEL _cmd, void (^changes)(void), void (^completion)(BOOL, NSError *)){ if(!PGEnabled && PGOrigPhotoPerformChanges){ ((void (*)(id, SEL, void (^)(void), void (^)(BOOL, NSError *)))PGOrigPhotoPerformChanges)(self, _cmd, changes, completion); return; } if(completion) completion(NO, PGBlockedError(@"Photo library write")); } static BOOL PG_PhotoPerformChangesAndWait(id self, SEL _cmd, void (^changes)(void), NSError **error){ if(!PGEnabled && PGOrigPhotoPerformChangesAndWait) return ((BOOL (*)(id, SEL, void (^)(void), NSError **))PGOrigPhotoPerformChangesAndWait)(self, _cmd, changes, error); if(error) *error=PGBlockedError(@"Photo library write"); return NO; } static void PGReplaceMethod(Class cls, SEL sel, IMP repl, IMP *store, BOOL isClassMethod){ if(!cls || *store) return; Method m=isClassMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel); if(!m) return; *store=method_getImplementation(m); method_setImplementation(m, repl); } static void PGInstallAntiCollectionHooks(void){ Class speech=NSClassFromString(@"SFSpeechRecognizer"); PGReplaceMethod(speech, NSSelectorFromString(@"authorizationStatus"), (IMP)PG_SpeechAuthorizationStatus, &PGOrigSpeechAuthStatus, YES); PGReplaceMethod(speech, NSSelectorFromString(@"requestAuthorization:"), (IMP)PG_SpeechRequestAuthorization, &PGOrigSpeechRequestAuth, YES); PGReplaceMethod(speech, NSSelectorFromString(@"recognitionTaskWithRequest:resultHandler:"), (IMP)PG_SpeechRecognitionTaskResult, &PGOrigSpeechTaskResult, NO); PGReplaceMethod(speech, NSSelectorFromString(@"recognitionTaskWithRequest:delegate:"), (IMP)PG_SpeechRecognitionTaskDelegate, &PGOrigSpeechTaskDelegate, NO); PGReplaceMethod(speech, NSSelectorFromString(@"supportsOnDeviceRecognition"), (IMP)PG_SpeechSupportsOnDevice, &PGOrigSpeechOnDevice, NO); Class photos=NSClassFromString(@"PHPhotoLibrary"); PGReplaceMethod(photos, NSSelectorFromString(@"performChanges:completionHandler:"), (IMP)PG_PhotoPerformChanges, &PGOrigPhotoPerformChanges, NO); PGReplaceMethod(photos, NSSelectorFromString(@"performChangesAndWait:error:"), (IMP)PG_PhotoPerformChangesAndWait, &PGOrigPhotoPerformChangesAndWait, NO); } typedef void (*PGWriteImageFunc)(UIImage *, id, SEL, void *); static void PG_UIImageWriteToSavedPhotosAlbum(UIImage *image, id target, SEL selector, void *context){ if(PGEnabled){ if(target && selector && [target respondsToSelector:selector]){ ((void (*)(id, SEL, UIImage *, NSError *, void *))objc_msgSend)(target, selector, image, PGBlockedError(@"Save image to photo library"), context); } return; } static PGWriteImageFunc orig=NULL; if(!orig) orig=(PGWriteImageFunc)dlsym((void *)-1, "UIImageWriteToSavedPhotosAlbum"); if(orig) orig(image, target, selector, context); } typedef struct { const void *replacement; const void *original; } PGInterpose; __attribute__((used)) static PGInterpose PGInterposeWriteImage __attribute__((section("__DATA,__interpose"))) = { (const void *)PG_UIImageWriteToSavedPhotosAlbum, (const void *)UIImageWriteToSavedPhotosAlbum }; @interface PrivacyGuardURLProtocol : NSURLProtocol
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
            PGInstallAntiCollectionHooks(); [handler installButton];
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                PGInstallAntiCollectionHooks(); [handler installButton];
            }];
            [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                PGInstallAntiCollectionHooks(); [handler installButton];
            }];
        });
    });
}

