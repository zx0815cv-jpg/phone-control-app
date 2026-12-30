#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>

// Experimental: leave WebKit defaults alone when this SPI is unavailable.
static BOOL PiPDisableGPUAudioCapture(WKPreferences *preferences, SEL list, SEL set) {
    Class cls = WKPreferences.class;
    if (![cls respondsToSelector:list] || ![preferences respondsToSelector:set]) return NO;
    NSArray *features = ((NSArray *(*)(id, SEL))[cls methodForSelector:list])(cls, list);
    SEL key = NSSelectorFromString(@"key");
    for (id feature in features) {
        if (![feature respondsToSelector:key]) continue;
        NSString *name = ((NSString *(*)(id, SEL))[feature methodForSelector:key])(feature, key);
        if (![name isEqualToString:@"CaptureAudioInGPUProcessEnabled"]) continue;
        ((void (*)(id, SEL, BOOL, id))[preferences methodForSelector:set])(preferences, set, NO, feature);
        return YES;
    }
    return NO;
}

static void PiPConfigureAudioCapture(WKPreferences *preferences) {
    if (PiPDisableGPUAudioCapture(preferences, NSSelectorFromString(@"_internalDebugFeatures"), NSSelectorFromString(@"_setEnabled:forInternalDebugFeature:"))) return;
    PiPDisableGPUAudioCapture(preferences, NSSelectorFromString(@"_features"), NSSelectorFromString(@"_setEnabled:forFeature:"));
}

static void PiPInstallLocalStreamObserver(WKWebView *web) {
    WKUserContentController *controller = web.configuration.userContentController;
    static char installed;
    if (!controller || objc_getAssociatedObject(controller, &installed)) return;
    objc_setAssociatedObject(controller, &installed, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *script =
        @"(()=>{const md=navigator.mediaDevices;if(!md||window.__phonePiPLocal)return;"
        @"const streams=new WeakSet(),tracks=new WeakSet(),ids=new Set(),wrapped=new WeakSet();"
        @"window.__phonePiPLocal=s=>!!s&&(streams.has(s)||(typeof s.getVideoTracks==='function'&&s.getVideoTracks().some(t=>tracks.has(t)||ids.has(t.id))));"
        @"const remember=s=>{try{if(s){streams.add(s);s.getVideoTracks().forEach(t=>{tracks.add(t);ids.add(t.id);});}}catch(e){}};"
        @"const install=()=>{const original=md.getUserMedia;if(typeof original!=='function'||wrapped.has(original))return;"
        @"const observe=function(...args){const result=Reflect.apply(original,this,args);result.then(remember,()=>{});return result;};"
        @"wrapped.add(observe);md.getUserMedia=observe;};"
        @"install();Promise.resolve().then(install);document.addEventListener('DOMContentLoaded',install,{once:true});})();";
    [controller addUserScript:[[WKUserScript alloc] initWithSource:script injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
}

static IMP PiPOriginalWebInitFrame;
static IMP PiPOriginalWebInitCoder;

static WKWebView *PiPWebInitFrame(id self, SEL cmd, CGRect frame, WKWebViewConfiguration *config) {
    PiPConfigureAudioCapture(config.preferences);
    WKWebView *web = ((WKWebView *(*)(id, SEL, CGRect, WKWebViewConfiguration *))PiPOriginalWebInitFrame)(self, cmd, frame, config);
    PiPInstallLocalStreamObserver(web);
    return web;
}

static WKWebView *PiPWebInitCoder(id self, SEL cmd, NSCoder *coder) {
    WKWebView *web = ((WKWebView *(*)(id, SEL, NSCoder *))PiPOriginalWebInitCoder)(self, cmd, coder);
    PiPInstallLocalStreamObserver(web);
    return web;
}

__attribute__((constructor)) static void PiPObserveLocalStreams(void) {
    Class cls = WKWebView.class;
    Method frame = class_getInstanceMethod(cls, @selector(initWithFrame:configuration:));
    Method coder = class_getInstanceMethod(cls, @selector(initWithCoder:));
    if (frame) PiPOriginalWebInitFrame = method_setImplementation(frame, (IMP)PiPWebInitFrame);
    if (coder) PiPOriginalWebInitCoder = method_setImplementation(coder, (IMP)PiPWebInitCoder);
}

@interface AVAudioSession (PiPMix)
- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category error:(NSError **)error;
- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error;
- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)error;
- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy options:(AVAudioSessionCategoryOptions)options error:(NSError **)error;
@end

static BOOL PiPCategoryAllowsMixing(AVAudioSessionCategory category) {
    return [category isEqualToString:AVAudioSessionCategoryPlayback] ||
           [category isEqualToString:AVAudioSessionCategoryPlayAndRecord] ||
           [category isEqualToString:AVAudioSessionCategoryMultiRoute];
}

@implementation AVAudioSession (PiPMix)
- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category error:(NSError **)error {
    if (!PiPCategoryAllowsMixing(category)) return [self piPMix_setCategory:category error:error];
    return [self setCategory:category withOptions:AVAudioSessionCategoryOptionMixWithOthers error:error];
}

- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (PiPCategoryAllowsMixing(category)) options |= AVAudioSessionCategoryOptionMixWithOthers;
    return [self piPMix_setCategory:category withOptions:options error:error];
}

- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (PiPCategoryAllowsMixing(category)) options |= AVAudioSessionCategoryOptionMixWithOthers;
    return [self piPMix_setCategory:category mode:mode options:options error:error];
}

- (BOOL)piPMix_setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (policy == AVAudioSessionRouteSharingPolicyDefault && PiPCategoryAllowsMixing(category)) {
        options |= AVAudioSessionCategoryOptionMixWithOthers;
    }
    return [self piPMix_setCategory:category mode:mode routeSharingPolicy:policy options:options error:error];
}
@end

static void PiPMixInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = AVAudioSession.class;
        SEL originals[] = {@selector(setCategory:error:), @selector(setCategory:withOptions:error:),
            @selector(setCategory:mode:options:error:), @selector(setCategory:mode:routeSharingPolicy:options:error:)};
        SEL replacements[] = {@selector(piPMix_setCategory:error:), @selector(piPMix_setCategory:withOptions:error:),
            @selector(piPMix_setCategory:mode:options:error:), @selector(piPMix_setCategory:mode:routeSharingPolicy:options:error:)};
        for (NSUInteger i = 0; i < sizeof(originals)/sizeof(originals[0]); i++) {
            Method original = class_getInstanceMethod(cls, originals[i]);
            Method replacement = class_getInstanceMethod(cls, replacements[i]);
            if (original && replacement) method_exchangeImplementations(original, replacement);
        }
    });
}

static const NSInteger kPiPButtonTag = 0x504950;
static const NSInteger kPiPSourceTag = 0x504951;
static const CGFloat kPiPExpandedWidth = 64.0;
static const CGFloat kPiPExpandedHeight = 40.0;
static const CGFloat kPiPCollapsedWidth = 12.0;
static const CGFloat kPiPCollapsedHeight = 64.0;
// Process-wide singletons: the button is added exactly once, no matter how
// many windows become key / how often the app becomes active.
static __weak UIButton *PiPSharedButton = nil;
static BOOL PiPInstallingButton = NO;

@interface PiPButtonHandler : NSObject <AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIButton *button;
@property (nonatomic) BOOL webPending;
@property (nonatomic, weak) WKWebView *lastPiPWebView;
@property (nonatomic) NSUInteger webAttemptToken;
@property (nonatomic, strong) AVPictureInPictureController *pictureInPictureController;
@property (nonatomic, strong) id pictureInPictureContentSource;
@property (nonatomic, strong) UIViewController *videoCallViewController;
@property (nonatomic, strong) UIImageView *snapshotImageView;
@property (nonatomic, strong) NSTimer *snapshotTimer;
@property (nonatomic, weak) UIView *sourceView;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *buttonConstraints;
@property (nonatomic, assign) CGPoint dragStartCenter;
@property (nonatomic, assign) BOOL collapsed;
@property (nonatomic, assign) BOOL collapsedOnLeft;
+ (instancetype)sharedHandler;
- (void)installButton;
@end

@implementation PiPButtonHandler

+ (instancetype)sharedHandler {
    static PiPButtonHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ handler = [[PiPButtonHandler alloc] init]; });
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
    if (PiPSharedButton && PiPSharedButton.window) return PiPSharedButton;
    UIButton *found = nil;
    for (UIWindow *window in [self allWindows]) {
        NSMutableArray<UIView *> *views = [NSMutableArray array];
        [self collectViewsFrom:window into:views];
        for (UIView *view in views) {
            if (view.tag == kPiPButtonTag && [view isKindOfClass:[UIButton class]]) {
                if (!found) {
                    found = (UIButton *)view;
                } else {
                    [view removeFromSuperview];
                }
            }
        }
    }
    PiPSharedButton = found;
    return found;
}

- (void)installButton {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (PiPInstallingButton) return;
        PiPInstallingButton = YES;
        UIButton *existing = [self existingButtonRemovingDuplicates];
        if (existing) {
            self.button = existing;
            [existing.window bringSubviewToFront:existing];
            PiPInstallingButton = NO;
            return;
        }
        UIWindow *window = [self keyWindow];
        if (!window) {
            PiPInstallingButton = NO;
            return;
        }
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = kPiPButtonTag;
        [button setTitle:@"子母" forState:UIControlStateNormal];
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16.0];
        button.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.6];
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
        [window addSubview:button];
        self.buttonConstraints = @[
            [button.trailingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-16.0],
            [button.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor constant:-16.0],
            [button.widthAnchor constraintEqualToConstant:kPiPExpandedWidth],
            [button.heightAnchor constraintEqualToConstant:kPiPExpandedHeight]
        ];
        [NSLayoutConstraint activateConstraints:self.buttonConstraints];
        [window bringSubviewToFront:button];
        self.button = button;
        PiPSharedButton = button;
        PiPInstallingButton = NO;
    });
}

- (void)collapseButton:(UIButton *)button toLeft:(BOOL)toLeft {
    UIWindow *window = button.window;
    if (!window) return;
    self.collapsed = YES;
    self.collapsedOnLeft = toLeft;
    CGFloat x = toLeft ? 0.0 : CGRectGetWidth(window.bounds) - kPiPCollapsedWidth;
    CGFloat y = button.center.y - kPiPCollapsedHeight / 2.0;
    y = MIN(MAX(y, window.safeAreaInsets.top), CGRectGetHeight(window.bounds) - window.safeAreaInsets.bottom - kPiPCollapsedHeight);
    [button setTitle:@"" forState:UIControlStateNormal];
    [UIView animateWithDuration:0.25 animations:^{
        button.frame = CGRectMake(x, y, kPiPCollapsedWidth, kPiPCollapsedHeight);
        button.layer.cornerRadius = kPiPCollapsedWidth / 2.0;
    }];
}

- (void)expandButton:(UIButton *)button animated:(BOOL)animated {
    UIWindow *window = button.window;
    if (!window) return;
    self.collapsed = NO;
    CGFloat x = self.collapsedOnLeft ? window.safeAreaInsets.left + 4.0
                                     : CGRectGetWidth(window.bounds) - window.safeAreaInsets.right - kPiPExpandedWidth - 4.0;
    CGFloat y = button.center.y - kPiPExpandedHeight / 2.0;
    y = MIN(MAX(y, window.safeAreaInsets.top), CGRectGetHeight(window.bounds) - window.safeAreaInsets.bottom - kPiPExpandedHeight);
    CGRect frame = CGRectMake(x, y, kPiPExpandedWidth, kPiPExpandedHeight);
    [button setTitle:@"子母" forState:UIControlStateNormal];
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
    [self buttonTapped:button];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

#pragma mark - Picture in Picture

- (void)activateAudioSessionForPiP {
    // PiP is often reported as not possible until a playback audio session
    // is active. MixWithOthers avoids interrupting the host app's audio.
    AVAudioSession *session = AVAudioSession.sharedInstance;
    // Do not replace an input-capable session while WebRTC is using the mic.
    NSString *category = session.category;
    if (![category isEqualToString:AVAudioSessionCategoryPlayAndRecord] &&
        ![category isEqualToString:AVAudioSessionCategoryRecord] &&
        ![category isEqualToString:AVAudioSessionCategoryMultiRoute]) {
        [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback
                     options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
    }
    [session setActive:YES error:nil];
}

- (BOOL)startController:(AVPictureInPictureController *)controller {
    if (!controller) return NO;
    controller.delegate = self;
    if (@available(iOS 14.2, *)) {
        controller.canStartPictureInPictureAutomaticallyFromInline = YES;
    }
    self.pictureInPictureController = controller;
    if (controller.isPictureInPicturePossible) {
        [controller startPictureInPicture];
        return YES;
    }
    // isPictureInPicturePossible frequently flips to YES a moment after the
    // controller is created / the audio session activates; retry briefly
    // instead of silently doing nothing.
    __weak AVPictureInPictureController *weakController = controller;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakController.isPictureInPicturePossible && !weakController.isPictureInPictureActive) {
            [weakController startPictureInPicture];
        }
    });
    return YES;
}

- (void)collectLayersFrom:(CALayer *)layer into:(NSMutableArray<CALayer *> *)result {
    [result addObject:layer];
    for (CALayer *sublayer in layer.sublayers) [self collectLayersFrom:sublayer into:result];
}

- (NSArray<CALayer *> *)layersInWindow:(UIWindow *)window ofClass:(Class)cls {
    NSMutableArray<CALayer *> *all = [NSMutableArray array];
    [self collectLayersFrom:window.layer into:all];
    NSMutableArray<CALayer *> *matches = [NSMutableArray array];
    for (CALayer *layer in all) {
        if ([layer isKindOfClass:cls] && CGRectGetWidth(layer.bounds) > 0 && CGRectGetHeight(layer.bounds) > 0) {
            [matches addObject:layer];
        }
    }
    [matches sortUsingComparator:^NSComparisonResult(CALayer *a, CALayer *b) {
        CGFloat areaA = CGRectGetWidth(a.bounds) * CGRectGetHeight(a.bounds);
        CGFloat areaB = CGRectGetWidth(b.bounds) * CGRectGetHeight(b.bounds);
        return areaA > areaB ? NSOrderedAscending : (areaA < areaB ? NSOrderedDescending : NSOrderedSame);
    }];
    return matches;
}

- (BOOL)startPlayerLayerPiPInWindow:(UIWindow *)window {
    for (CALayer *layer in [self layersInWindow:window ofClass:[AVPlayerLayer class]]) {
        AVPlayerLayer *playerLayer = (AVPlayerLayer *)layer;
        if (!playerLayer.player) continue;
        AVPictureInPictureController *controller = [[AVPictureInPictureController alloc] initWithPlayerLayer:playerLayer];
        if ([self startController:controller]) return YES;
    }
    return NO;
}

// Custom players / WebRTC render into an AVSampleBufferDisplayLayer instead
// of an AVPlayerLayer; iOS 15+ can build PiP directly from that layer.
- (BOOL)startSampleBufferPiPInWindow:(UIWindow *)window {
    if (@available(iOS 15.0, *)) {
        for (CALayer *layer in [self layersInWindow:window ofClass:[AVSampleBufferDisplayLayer class]]) {
            AVSampleBufferDisplayLayer *sampleLayer = (AVSampleBufferDisplayLayer *)layer;
            AVPictureInPictureControllerContentSource *source =
                [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:sampleLayer playbackDelegate:self];
            if (!source) continue;
            self.pictureInPictureContentSource = source;
            AVPictureInPictureController *controller = [[AVPictureInPictureController alloc] initWithContentSource:source];
            if ([self startController:controller]) return YES;
        }
    }
    return NO;
}

#pragma mark AVPictureInPictureSampleBufferPlaybackDelegate

- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)pictureInPictureController {
    return CMTimeRangeMake(kCMTimeNegativeInfinity, kCMTimePositiveInfinity);
}
- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)pictureInPictureController {
    return NO;
}
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController didTransitionToRenderSize:(CMVideoDimensions)newRenderSize {
}
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController setPlaying:(BOOL)playing {
}

#pragma mark VideoCall fallback (no player / sample-buffer layer at all)

- (UIImage *)validSnapshotInWindow:(UIWindow *)window {
    if (!window || window.hidden || CGRectIsEmpty(window.bounds) ||
        window.windowScene.activationState == UISceneActivationStateBackground ||
        UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return nil;
    BOOL buttonHidden = self.button.hidden;
    self.button.hidden = YES;
    __block BOOL drawn = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:window.bounds];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        drawn = [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:NO];
    }];
    self.button.hidden = buttonHidden;
    if (!drawn || !image.CGImage) return nil;
    // Reject an empty/black capture without replacing the last good frame.
    unsigned char pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    if (!space) return nil;
    CGContextRef probe = CGBitmapContextCreate(pixels, 16, 16, 8, 16 * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!probe) return nil;
    CGContextDrawImage(probe, CGRectMake(0, 0, 16, 16), image.CGImage);
    CGContextRelease(probe);
    for (NSUInteger i = 0; i < sizeof(pixels); i += 4) {
        if (pixels[i] > 8 || pixels[i+1] > 8 || pixels[i+2] > 8) return image;
    }
    return nil;
}

// Last resort so the button always does something: an
// AVPictureInPictureVideoCallViewController (iOS 15+) showing a live
// snapshot of the window, anchored to a tiny source view in the window.
- (BOOL)startVideoCallPiPInWindow:(UIWindow *)window firstFrame:(UIImage *)firstFrame {
    if (!firstFrame) return NO;
    if (@available(iOS 15.0, *)) {
        UIView *sourceView = [window viewWithTag:kPiPSourceTag];
        if (!sourceView) {
            sourceView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 2, 2)];
            sourceView.tag = kPiPSourceTag;
            sourceView.alpha = 0.01;
            sourceView.userInteractionEnabled = NO;
            [window addSubview:sourceView];
        }
        self.sourceView = sourceView;
        AVPictureInPictureVideoCallViewController *videoCallVC = [[AVPictureInPictureVideoCallViewController alloc] init];
        videoCallVC.view.backgroundColor = UIColor.blackColor;
        UIImageView *imageView = [[UIImageView alloc] initWithFrame:videoCallVC.view.bounds];
        imageView.contentMode = UIViewContentModeScaleAspectFit;
        imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [videoCallVC.view addSubview:imageView];
        self.videoCallViewController = videoCallVC;
        self.snapshotImageView = imageView;
        imageView.image = firstFrame;
        [self.snapshotTimer invalidate];
        __weak PiPButtonHandler *weakSelf = self;
        self.snapshotTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
            UIImage *frame = [weakSelf validSnapshotInWindow:window];
            if (frame) weakSelf.snapshotImageView.image = frame;
        }];
        AVPictureInPictureControllerContentSource *source =
            [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:sourceView contentViewController:videoCallVC];
        if (!source) return NO;
        self.pictureInPictureContentSource = source;
        AVPictureInPictureController *controller = [[AVPictureInPictureController alloc] initWithContentSource:source];
        return [self startController:controller];
    }
    return NO;
}

- (NSArray<WKWebView *> *)webViewsForPiPFromWindow:(UIWindow *)window {
    NSMutableOrderedSet<UIWindow *> *windows = [NSMutableOrderedSet orderedSet];
    if (window) [windows addObject:window];
    // The PiP button and WebKit content need not be in the same window.
    // UIKit visibility during resign-active does not describe DOM visibility.
    for (UIWindow *candidate in [self allWindows]) {
        if (!window.windowScene || candidate.windowScene == window.windowScene) [windows addObject:candidate];
    }
    NSMutableOrderedSet<WKWebView *> *webViews = [NSMutableOrderedSet orderedSet];
    for (UIWindow *candidate in windows) {
        NSMutableArray<UIView *> *views = [NSMutableArray array];
        [self collectViewsFrom:candidate into:views];
        for (UIView *view in views) {
            if ([view isKindOfClass:WKWebView.class]) [webViews addObject:(WKWebView *)view];
        }
    }
    if (self.lastPiPWebView && (!self.lastPiPWebView.window ||
        self.lastPiPWebView.window.windowScene == window.windowScene)) {
        [webViews addObject:self.lastPiPWebView];
    }
    return webViews.array;
}

- (void)startPreferredPiPInWindow:(UIWindow *)window {
    if (!window || self.webPending || self.pictureInPictureController) return;
    self.webPending = YES;
    NSUInteger token = ++self.webAttemptToken;
    NSArray<WKWebView *> *webViews = [self webViewsForPiPFromWindow:window];
    UIImage *firstFrame = [self validSnapshotInWindow:window];
    void (^finish)(void) = ^{
        self.webPending = NO;
    };
    void (^fallback)(void) = ^{
        // Do not change or activate WebRTC's audio session while looking for PiP.
        if (webViews.count == 0) [self activateAudioSessionForPiP];
        if (![self startPlayerLayerPiPInWindow:window] &&
            ![self startSampleBufferPiPInWindow:window]) {
            [self startVideoCallPiPInWindow:window firstFrame:firstFrame];
        }
        finish();
    };
    if (!webViews.count) { fallback(); return; }
    NSString *script =
        @"const mode='picture-in-picture'; let best=null, area=0, index=-1;"
        @"const videos=Array.from(document.querySelectorAll('video'));"
        @"for (let i=0;i<videos.length;i++) { const v=videos[i];"
        @"if(window.__phonePiPLocal && window.__phonePiPLocal(v.srcObject)) continue;"
        @"if(v.readyState<2 || v.videoWidth<=0 || v.paused || v.ended) continue;"
        @"const r=v.getBoundingClientRect(); let l=Math.max(0,r.left),t=Math.max(0,r.top),rr=Math.min(innerWidth,r.right),b=Math.min(innerHeight,r.bottom);"
        @"for(let n=v;n;n=n.parentElement){const s=getComputedStyle(n);"
        @"if(s.display==='none'||s.visibility!=='visible'||Number(s.opacity)===0){rr=l;break;}"
        @"if(n!==v){const q=n.getBoundingClientRect();"
        @"if(s.overflowX!=='visible'){l=Math.max(l,q.left);rr=Math.min(rr,q.right);}"
        @"if(s.overflowY!=='visible'){t=Math.max(t,q.top);b=Math.min(b,q.bottom);} }}"
        @"const a=Math.max(0,rr-l)*Math.max(0,b-t); if(a>area){best=v;area=a;index=i;} }"
        @"if(!best) return {status:'no visible playing video'};"
        @"const info='video['+index+']'+(best.id?' #'+best.id.slice(0,48):'')+' '+best.videoWidth+'x'+best.videoHeight+(best.srcObject?' srcObject':' src');"
        @"if(probe) return {status:'found',info,area};"
        @"if(best.webkitPresentationMode===mode) return {status:'WebKit PiP mode',info};"
        @"if(!best.webkitSetPresentationMode || !best.webkitSupportsPresentationMode || !best.webkitSupportsPresentationMode(mode)) return {status:'WebKit PiP unsupported',info};"
        @"return await new Promise(resolve=>{let timer; const finish=status=>{clearTimeout(timer);best.removeEventListener('webkitpresentationmodechanged',changed);resolve({status,info});};"
        @"const changed=()=>{if(best.webkitPresentationMode===mode) finish('WebKit PiP mode');};"
        @"best.addEventListener('webkitpresentationmodechanged',changed);"
        @"timer=setTimeout(()=>finish('WebKit PiP not confirmed'),700);"
        @"try{best.webkitSetPresentationMode(mode);changed();}catch(e){finish('WebKit PiP error: '+e.name);} });";
    if (@available(iOS 15.0, *)) {
        dispatch_group_t group = dispatch_group_create();
        __block WKWebView *bestWeb = nil;
        __block CGFloat bestArea = 0;
        __block NSUInteger failed = 0;
        for (WKWebView *web in webViews) {
            dispatch_group_enter(group);
            [web callAsyncJavaScript:script arguments:@{@"probe": @YES} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id result, NSError *error) {
                NSDictionary *data = [result isKindOfClass:NSDictionary.class] ? result : nil;
                if (error || !data) {
                    failed++;
                } else if ([data[@"area"] doubleValue] > bestArea) {
                    bestArea = [data[@"area"] doubleValue];
                    bestWeb = web;
                }
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            if (!self.webPending || self.webAttemptToken != token) return;
            if (!bestWeb) {
                if (failed) finish();
                else fallback();
                return;
            }
            self.lastPiPWebView = bestWeb;
            [bestWeb callAsyncJavaScript:script arguments:@{@"probe": @NO} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id result, NSError *error) {
                if (!self.webPending || self.webAttemptToken != token) return;
                finish();
            }];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (self.webPending && self.webAttemptToken == token) finish();
        });
    } else finish();
}

- (void)buttonTapped:(UIButton *)sender {
    if (self.pictureInPictureController.isPictureInPictureActive) {
        [self.pictureInPictureController stopPictureInPicture];
        return;
    }
    [self startPiPForBackground];
}

- (void)startPiPForBackground {
    if (![AVPictureInPictureController isPictureInPictureSupported]) return;
    [self startPreferredPiPInWindow:self.button.window ?: [self keyWindow]];
}

#pragma mark AVPictureInPictureControllerDelegate

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [self.snapshotTimer invalidate];
    self.snapshotTimer = nil;
    self.snapshotImageView = nil;
    self.videoCallViewController = nil;
    self.pictureInPictureContentSource = nil;
    self.pictureInPictureController = nil;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController failedToStartPictureInPictureWithError:(NSError *)error {
    [self pictureInPictureControllerDidStopPictureInPicture:pictureInPictureController];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    completionHandler(YES);
}

@end

__attribute__((constructor))
static void PiPButtonInitialize(void) {
    // Observers are registered exactly once; registering them on every
    // constructor run / activation was another path to duplicate buttons.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        PiPMixInstall();
        dispatch_async(dispatch_get_main_queue(), ^{
            PiPButtonHandler *handler = [PiPButtonHandler sharedHandler];
            [handler installButton];
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                              object:nil
                                                               queue:NSOperationQueue.mainQueue
                                                          usingBlock:^(NSNotification *notification) {
                [handler installButton];
            }];
            [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                              object:nil
                                                               queue:NSOperationQueue.mainQueue
                                                          usingBlock:^(NSNotification *notification) {
                [handler installButton];
            }];
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *notification) {
                [handler startPiPForBackground];
            }];
        });
    });
}
