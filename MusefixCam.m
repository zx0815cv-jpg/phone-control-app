#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSString *MusefixOverlayPath(void) {
return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"musefix-overlay.png"];
}

static NSString *MusefixJS(void) {
static NSString *js = nil;
static dispatch_once_t once;
dispatch_once(&once, ^{
js = @"(function(){"
@"if(window.__musefixCam)return;window.__musefixCam=1;"
@"function dbg(s){try{var d=document.getElementById('mfxDbg');if(!d){d=document.createElement('div');d.id='mfxDbg';d.style.cssText='position:fixed;top:8px;left:8px;z-index:2147483647;background:rgba(0,0,0,.6);color:#0f0;font-size:11px;padding:4px 6px;border-radius:4px;max-width:60%;white-space:pre-wrap;';(document.body||document.documentElement).appendChild(d);}var a=d.textContent?d.textContent.split('\\n'):[];a.push(s);if(a.length>8)a=a.slice(-8);d.textContent=a.join('\\n');}catch(e){}}"
@"var md=navigator.mediaDevices;if(!md||!md.getUserMedia)return;"
@"var orig=md.getUserMedia.bind(md);var IMG='%@';var im=null,imOK=0;var gn=0;"
@"function ld(){if(!IMG)return;var t=new Image();t.onload=function(){im=t;imOK=1;dbg('圖就緒');};t.src=IMG;}ld();"
@"window.__musefixSetImg=function(d){IMG=d;im=null;imOK=0;ld();};"
@"function build(real){var cv=document.createElement('canvas');cv.width=640;cv.height=480;"
@"cv.style.cssText='position:fixed;left:-99999px;top:0;width:640px;height:480px;';"
@"document.documentElement.appendChild(cv);"
@"if(typeof cv.captureStream!=='function'){dbg('沒captureStream');return real||new MediaStream();}"
@"var cx=cv.getContext('2d');var vd=null,vok=0;"
@"if(real&&real.getVideoTracks().length){vd=document.createElement('video');vd.muted=true;vd.autoplay=true;"
@"vd.setAttribute('playsinline','');vd.playsInline=true;vd.srcObject=real;"
@"vd.onplaying=function(){vok=1;dbg('鏡頭播');};var pp=vd.play();if(pp&&pp.catch)pp.catch(function(){});}"
@"function cov(s,w,h){var r=Math.max(640/w,480/h);cx.drawImage(s,(640-w*r)/2,(480-h*r)/2,w*r,h*r);}"
@"function fr(){try{if(imOK&&im)cov(im,im.width,im.height);"
@"else if(vok&&vd.videoWidth)cov(vd,vd.videoWidth,vd.videoHeight);"
@"else{cx.fillStyle='#000';cx.fillRect(0,0,640,480);}}catch(e){}requestAnimationFrame(fr);}"
@"requestAnimationFrame(fr);var out=cv.captureStream(30);"
@"if(real)real.getAudioTracks().forEach(function(t){out.addTrack(t);});return out;}"
@"md.getUserMedia=function(c){gn++;var t='GUM'+gn+(window.top===window?'主':'子')+(c&&c.video?'V':'v')+(c&&c.audio?'A':'a');dbg(t);"
@"if(!c||!c.video)return orig(c);"
@"return orig(c).then(function(r){var s=build(r);dbg(t+(s!==r?'組':'原'));return s;},"
@"function(e){if(imOK){var s=build(null);dbg(t+'圖');return s;}dbg(t+'敗');throw e;});};"
@"if(navigator.webkitGetUserMedia){navigator.webkitGetUserMedia=function(c,ok,er){md.getUserMedia({video:!!(c&&c.video),audio:!!(c&&c.audio)}).then(ok,er);};}"
@"if(window.top!==window)return;"
@"function mk(id,txt,rgt,fn){var b=document.createElement('button');b.id=id;b.textContent=txt;"
@"b.style.cssText='position:fixed;top:8px;right:'+rgt+'px;z-index:2147483647;padding:8px 12px;background:rgba(0,0,0,.6);color:#fff;border:1px solid #fff;border-radius:8px;font-size:15px;';"
@"b.onclick=fn;return b;}"
@"function ui(){if(!document.body)return;"
@"if(!document.getElementById('mfxBtn'))document.body.appendChild(mk('mfxBtn','換圖',8,function(){try{window.webkit.messageHandlers.musefixPick.postMessage('1');}catch(e){}}));"
@"if(!document.getElementById('mfxX'))document.body.appendChild(mk('mfxX','還原',84,function(){try{window.webkit.messageHandlers.musefixClear.postMessage('1');}catch(e){}window.__musefixSetImg('');}));}"
@"ui();setInterval(ui,2000);document.addEventListener('DOMContentLoaded',ui);dbg('載入'+(IMG?'有圖':'無圖'));"
@"})();";
});
return js;
}

@interface MusefixPicker: NSObject <UIImagePickerControllerDelegate, UINavigationControllerDelegate, WKScriptMessageHandler>
@property (nonatomic, strong) UIImagePickerController *pk;
@property (nonatomic, weak) WKWebView *wv;
@end

@implementation MusefixPicker
- (void)userContentController:(WKUserContentController *)cc didReceiveScriptMessage:(WKScriptMessage *)m {
if ([m.name isEqualToString:@"musefixClear"]) {
[[NSFileManager defaultManager] removeItemAtPath:MusefixOverlayPath() error:nil];
return;
}
if (![m.name isEqualToString:@"musefixPick"]) return;
if (self.pk) return;
UIWindow *win = nil;
for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
if ([sc isKindOfClass:[UIWindowScene class]] && sc.activationState == UISceneActivationStateForegroundActive) {
for (UIWindow *w in ((UIWindowScene *)sc).windows) {
if (w.isKeyWindow) { win = w; break; }
}
if (!win && ((UIWindowScene *)sc).windows.count) win = ((UIWindowScene *)sc).windows.firstObject;
if (win) break;
}
}
if (!win) win = [UIApplication sharedApplication].keyWindow;
UIViewController *top = win.rootViewController;
if (!top) return;
while (top.presentedViewController) top = top.presentedViewController;
if (top.isBeingPresented || top.isBeingDismissed || top.transitionCoordinator) return;
if ([top isKindOfClass:[UIImagePickerController class]] || [top isKindOfClass:[UIAlertController class]]) return;
self.wv = m.webView;
UIImagePickerController *pk = [UIImagePickerController new];
pk.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
pk.delegate = self;
self.pk = pk;
[top presentViewController:pk animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
UIImage *up = info[UIImagePickerControllerOriginalImage];
if (up) {
CGFloat mx = MAX(up.size.width, up.size.height);
if (mx > 1080.0) {
CGFloat sc = 1080.0 / mx;
CGSize sz = CGSizeMake(round(up.size.width * sc), round(up.size.height * sc));
UIGraphicsBeginImageContextWithOptions(sz, YES, 1.0);
[up drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
up = UIGraphicsGetImageFromCurrentImageContext();
UIGraphicsEndImageContext();
}
NSData *d = UIImagePNGRepresentation(up);
if (d) {
[d writeToFile:MusefixOverlayPath() atomically:YES];
WKWebView *w = self.wv;
if (w) [w evaluateJavaScript:[NSString stringWithFormat:@"window.__musefixSetImg&&window.__musefixSetImg('data:image/png;base64,%@');", [d base64EncodedStringWithOptions:0]] completionHandler:nil];
if (d) img = [@"data:image/png;base64," stringByAppendingString:[d base64EncodedStringWithOptions:0]];;
}
}
__weak MusefixPicker *ws = self;
[picker dismissViewControllerAnimated:YES completion:^{ ws.pk = nil; }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
__weak MusefixPicker *ws = self;
[picker dismissViewControllerAnimated:YES completion:^{ ws.pk = nil; }];
}

@end
static MusefixPicker *MusefixShared(void) {
static MusefixPicker *s = nil;
static dispatch_once_t o;
dispatch_once(&o, ^{ s = [MusefixPicker new]; });
return s;
}

static void MusefixInstall(WKWebView *wv) {
static char kInst = 0;
if (!wv || objc_getAssociatedObject(wv, &kInst)) return;
objc_setAssociatedObject(wv, &kInst, @(YES), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
NSString *img = @"";
if (d) img = [@"data:image/png;base64," stringByAppendingString:[d base64EncodedStringWithOptions:0]];
if (d) img = [@"data:image/png;base64," stringByAppendingString:[d base64EncodedStringWithOptions:0];
WKUserContentController *cc = wv.configuration.userContentController;
[cc addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithFormat:MusefixJS(), img] injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
[cc addScriptMessageHandler:MusefixShared() name:@"musefixPick"];
[cc addScriptMessageHandler:MusefixShared() name:@"musefixClear"];
}

static IMP MusefixO1 = NULL;
static IMP MusefixO2 = NULL;

static WKWebView *MusefixInitFrame(id self, SEL sel, CGRect frame, WKWebViewConfiguration *cfg) {
WKWebView *wv = ((WKWebView *(*)(id, SEL, CGRect, WKWebViewConfiguration *))MusefixO1)(self, sel, frame, cfg);
@try { MusefixInstall(wv); } @catch (NSException *e) {}
return wv;
}

static WKWebView *MusefixInitCoder(id self, SEL sel, NSCoder *dec) {
WKWebView *wv = ((WKWebView *(*)(id, SEL, NSCoder *))MusefixO2)(self, sel, dec);
@try { MusefixInstall(wv); } @catch (NSException *e) {}
return wv;
}

__attribute__((constructor)) static void MusefixCamCtor(void) {
Class c = objc_getClass("WKWebView");
if (!c) return;
Method m = class_getInstanceMethod(c, @selector(initWithFrame:configuration:));
if (m) MusefixO1 = method_setImplementation(m, (IMP)MusefixInitFrame);
m = class_getInstanceMethod(c, @selector(initWithCoder:));
if (m) MusefixO2 = method_setImplementation(m, (IMP)MusefixInitCoder);
}
