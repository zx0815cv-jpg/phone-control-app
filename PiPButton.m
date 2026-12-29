#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>

static const NSInteger kPiPButtonTag = 0x504950;

@interface PiPButtonHandler : NSObject <AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) AVPictureInPictureController *pictureInPictureController;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *buttonConstraints;
@property (nonatomic, assign) CGPoint dragStartCenter;
+ (instancetype)sharedHandler;
- (void)installButton;
@end

@implementation PiPButtonHandler

+ (instancetype)sharedHandler {
    static PiPButtonHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handler = [[PiPButtonHandler alloc] init];
    });
    return handler;
}

- (UIWindow *)keyWindow {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow) {
                return window;
            }
            if (!fallback && !window.hidden) {
                fallback = window;
            }
        }
    }
    return fallback;
}

- (void)installButton {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [self keyWindow];
        if (!window) {
            return;
        }
        UIView *existing = [window viewWithTag:kPiPButtonTag];
        if (existing) {
            [window bringSubviewToFront:existing];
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
        UIPanGestureRecognizer *panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        panGesture.delegate = self;
        [button addGestureRecognizer:panGesture];
        UITapGestureRecognizer *tapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tapGesture.delegate = self;
        [tapGesture requireGestureRecognizerToFail:panGesture];
        [button addGestureRecognizer:tapGesture];
        [window addSubview:button];
        self.buttonConstraints = @[
            [button.trailingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-16.0],
            [button.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor constant:-16.0],
            [button.widthAnchor constraintGreaterThanOrEqualToConstant:64.0],
            [button.heightAnchor constraintEqualToConstant:40.0]
        ];
        [NSLayoutConstraint activateConstraints:self.buttonConstraints];
        [window bringSubviewToFront:button];
        self.button = button;
    });
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *button = gesture.view;
    UIWindow *window = button.window;
    if (!button || !window) {
        return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.dragStartCenter = button.center;
        if (self.buttonConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.buttonConstraints];
            self.buttonConstraints = nil;
        }
        button.translatesAutoresizingMaskIntoConstraints = YES;
        [window bringSubviewToFront:button];
    }
    if (gesture.state == UIGestureRecognizerStateChanged || gesture.state == UIGestureRecognizerStateEnded) {
        CGPoint translation = [gesture translationInView:window];
        CGPoint center = CGPointMake(self.dragStartCenter.x + translation.x,
                                     self.dragStartCenter.y + translation.y);
        UIEdgeInsets safeArea = window.safeAreaInsets;
        CGFloat halfWidth = CGRectGetWidth(button.bounds) / 2.0;
        CGFloat halfHeight = CGRectGetHeight(button.bounds) / 2.0;
        CGFloat minX = safeArea.left + halfWidth;
        CGFloat maxX = CGRectGetWidth(window.bounds) - safeArea.right - halfWidth;
        CGFloat minY = safeArea.top + halfHeight;
        CGFloat maxY = CGRectGetHeight(window.bounds) - safeArea.bottom - halfHeight;
        center.x = MIN(MAX(center.x, minX), maxX);
        center.y = MIN(MAX(center.y, minY), maxY);
        button.center = center;
    }
}

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateEnded) {
        [self buttonTapped:(UIButton *)gesture.view];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)collectViewsFrom:(UIView *)view into:(NSMutableArray<UIView *> *)result {
    [result addObject:view];
    for (UIView *subview in view.subviews) {
        [self collectViewsFrom:subview into:result];
    }
}

- (void)collectPlayerLayersFrom:(CALayer *)layer into:(NSMutableArray<AVPlayerLayer *> *)result {
    if ([layer isKindOfClass:[AVPlayerLayer class]]) {
        AVPlayerLayer *playerLayer = (AVPlayerLayer *)layer;
        if (playerLayer.player) {
            [result addObject:playerLayer];
        }
    }
    for (CALayer *sublayer in layer.sublayers) {
        [self collectPlayerLayersFrom:sublayer into:result];
    }
}

- (BOOL)startNativePictureInPictureInWindow:(UIWindow *)window {
    if (![AVPictureInPictureController isPictureInPictureSupported]) {
        return NO;
    }
    NSMutableArray<AVPlayerLayer *> *playerLayers = [NSMutableArray array];
    [self collectPlayerLayersFrom:window.layer into:playerLayers];
    [playerLayers sortUsingComparator:^NSComparisonResult(AVPlayerLayer *first, AVPlayerLayer *second) {
        CGFloat firstArea = CGRectGetWidth(first.bounds) * CGRectGetHeight(first.bounds);
        CGFloat secondArea = CGRectGetWidth(second.bounds) * CGRectGetHeight(second.bounds);
        if (firstArea > secondArea) {
            return NSOrderedAscending;
        }
        if (firstArea < secondArea) {
            return NSOrderedDescending;
        }
        return NSOrderedSame;
    }];
    for (AVPlayerLayer *playerLayer in playerLayers) {
        AVPictureInPictureController *controller = [[AVPictureInPictureController alloc] initWithPlayerLayer:playerLayer];
        if (!controller) {
            continue;
        }
        controller.delegate = self;
        if (@available(iOS 14.2, *)) {
            controller.canStartPictureInPictureAutomaticallyFromInline = YES;
        }
        self.pictureInPictureController = controller;
        if (controller.isPictureInPicturePossible) {
            [controller startPictureInPicture];
            return YES;
        }
    }
    return NO;
}

- (BOOL)startWebPictureInPictureInWindow:(UIWindow *)window {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    [self collectViewsFrom:window into:views];
    WKWebView *largestWebView = nil;
    CGFloat largestArea = 0.0;
    for (UIView *view in views) {
        if ([view isKindOfClass:[WKWebView class]]) {
            CGFloat area = CGRectGetWidth(view.bounds) * CGRectGetHeight(view.bounds);
            if (area > largestArea) {
                largestArea = area;
                largestWebView = (WKWebView *)view;
            }
        }
    }
    if (!largestWebView) {
        return NO;
    }
    NSString *javaScript =
        @"(function(){"
        @"var videos=Array.from(document.querySelectorAll('video'));"
        @"var video=null;var largestArea=0;"
        @"videos.forEach(function(candidate){var rect=candidate.getBoundingClientRect();var area=rect.width*rect.height;if(area>largestArea){largestArea=area;video=candidate;}});"
        @"if(!video){return 'no-video';}"
        @"if(typeof video.webkitSetPresentationMode==='function'){"
        @"try{video.webkitSetPresentationMode('fullscreen');}catch(e){}"
        @"setTimeout(function(){try{video.webkitSetPresentationMode('picture-in-picture');}catch(e){}},800);"
        @"return 'webkit-fullscreen-then-pip';}"
        @"if(typeof video.requestPictureInPicture==='function'){var result=video.requestPictureInPicture();if(result&&typeof result.catch==='function'){result.catch(function(){});}return 'request-pip';}"
        @"return 'unsupported';"
        @"})();";
    [largestWebView evaluateJavaScript:javaScript completionHandler:nil];
    return YES;
}

- (void)buttonTapped:(UIButton *)sender {
    UIWindow *window = sender.window ?: [self keyWindow];
    if (!window) {
        return;
    }
    if ([self startNativePictureInPictureInWindow:window]) {
        return;
    }
    [self startWebPictureInPictureInWindow:window];
}

@end

__attribute__((constructor))
static void PiPButtonInitialize(void) {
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
    });
}
