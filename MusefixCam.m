#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSString *OverlayPath(void) {
return [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/musefix-overlay.png"];
}

static NSString *BuildJS(void) {
NSString *img = @"";
NSData *d = [NSData dataWithContentsOfFile:OverlayPath()];
if (d) {
img = [@"data:image/png;base64," stringByAppendingString:[d base64EncodedStringWithOptions:0]];
}
NSString *js = @"(function(){"
@"if(window.__musefixCam)return;window.__musefixCam=1;"
@"var IMG='__IMG__';"
@"var md=navigator.mediaDevices;"
@"if(!md||!md.getUserMedia)return;"
@"var orig=md.getUserMedia.bind(md);"
@"md.getUserMedia=function(c){"
@"if(!c||!c.video||!IMG)return orig(c);"
@"return new Promise(function(res,rej){"
@"var im=new Image();"
@"im.onload=function(){"
@"var cv=document.createElement('canvas');"
@"cv.width=640;cv.height=480;"
@"var x=cv.getContext('2d');"
@"var r=Math.max(640/im.width,480/im.height);"
@"var dw=im.width*r,dh=im.height*r;"
@"x.drawImage(im,(640-dw)/2,(480-dh)/2,dw,dh);"
@"var s=cv.captureStream(30);"
@"if(c.audio){"
@"orig({audio:true}).then(function(a){"
@"a.getAudioTracks().forEach(function(t){s.addTrack(t);});res(s);"
@"}).catch(function(){res(s);});"
@"}else res(s);"
@"};"
@"im.onerror=function(){orig(c).then(res).catch(rej);};"
@"im.src=IMG;});};"
@"if(window.top===window.self){"
@"var b=document.createElement('button');"
@"b.textContent='換圖';"
@"b.style.cssText='position:fixed;top:8px;right:8px;z-index:2147483647;opacity:.5;padding:6px 10px;border-radius:8px;font-size:14px;';"
@"b.onclick=function(){window.webkit.messageHandlers.musefixPick.postMessage('');};"
@"function add(){document.body&&document.body.appendChild(b);}"
@"if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',add);else add();"
@"}"
@"})();";
return [js stringByReplacingOccurrencesOfString:@"__IMG__" withString:img];
}

@interface MusefixPicker: NSObject <WKScriptMessageHandler, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) UIImagePickerController *pk;
@property (nonatomic, weak) WKWebView *web;
@end

@implementation MusefixPicker
- (void)userContentController:(WKUserContentController *)cc didReceiveScriptMessage:(WKScriptMessage *)m {
if (![m.name isEqualToString:@"musefixPick"]) return;
self.web = m.webView;
dispatch_async(dispatch_get_main_queue(), ^{
self.pk = [UIImagePickerController new];
self.pk.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
self.pk.delegate = self;
[[UIApplication sharedApplication].keyWindow.rootViewController presentViewController:self.pk animated:YES completion:nil];
});
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)i {
UIImage *raw = i[UIImagePickerControllerOriginalImage];
CGFloat sc = MIN(1, 1080.0 / MAX(raw.size.width, raw.size.height));
CGSize sz = CGSizeMake(raw.size.width * sc, raw.size.height * sc);
UIGraphicsBeginImageContextWithOptions(sz, NO, 1);
[raw drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
UIImage *up = UIGraphicsGetImageFromCurrentImageContext();
UIGraphicsEndImageContext();
[UIImagePNGRepresentation(up) writeToFile:OverlayPath() atomically:YES];
WKWebView *w = self.web;
[p dismissViewControllerAnimated:YES completion:^{ [w reload]; }];
self.pk = nil;
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
self.pk = nil;
[p dismissViewControllerAnimated:YES completion:nil];
}
@end

static MusefixPicker *gPicker;
static void HookController(WKUserContentController *cc) {
@try {
[cc addUserScript:[[WKUserScript alloc] initWithSource:BuildJS() injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
if (!gPicker) gPicker = [MusefixPicker new];
[cc addScriptMessageHandler:gPicker name:@"musefixPick"];
} @catch (NSException *e) {}
}

static IMP gOrigInit;
static id NewInit(id self, SEL _cmd, CGRect frame, WKWebViewConfiguration *config) {
HookController(config.userContentController);
return ((id(*)(id, SEL, CGRect, WKWebViewConfiguration *))gOrigInit)(self, _cmd, frame, config);
}

static IMP gOrigCoder;
static id NewCoder(id self, SEL _cmd, NSCoder *c) {
id r = ((id(*)(id, SEL, NSCoder *))gOrigCoder)(self, _cmd, c);
@try { HookController([(WKWebView *)r configuration].userContentController); } @catch (NSException *e) {}
return r;
}

__attribute__((constructor))
static void MusefixCamCtor(void) {
Method m = class_getInstanceMethod(objc_getClass("WKWebView"), @selector(initWithFrame:configuration:));
if (m) { gOrigInit = method_getImplementation(m); method_setImplementation(m, (IMP)NewInit); }
Method m2 = class_getInstanceMethod(objc_getClass("WKWebView"), @selector(initWithCoder:));
if (m2) { gOrigCoder = method_getImplementation(m2); method_setImplementation(m2, (IMP)NewCoder); }
}
