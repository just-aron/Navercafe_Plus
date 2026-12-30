// CafeLinkExternal 0.2.0 - 네이버 카페 iOS 앱의 외부 링크를 기본 브라우저로 연다.
// (광고 제거 트윅과는 별개의 독립 트윅이다. Substrate 없이 Objective-C 런타임만 사용한다.)
//
// 처리 대상:
//  - 앱 안 사파리 창(SFSafariViewController): URL 은 외부에 노출되지 않으므로 init 때 기억해 두었다가,
//    present 시점에 창을 띄우지 않고 기본 브라우저로 연다.
//  - 앱 자체 웹 화면(CafeAppCommon.CafeInAppWebViewController): 화면이 뜬 직후 안의 WKWebView 가
//    로드하는 주소를 확인해, 외부 주소면 기본 브라우저로 열고 그 화면을 닫는다.
//  - 설정: CafeTweakSettings 의 "외부 링크를 기본 브라우저로"(CafeTweak.link) 스위치를 따른다.
//    (없으면 켜짐. 앱 시작 시 한 번 읽으므로 바꾼 뒤에는 앱을 다시 실행해야 한다.)
//  - 네이버 도메인(*.naver.com: 카페 안 페이지, 로그인, 결제 등)은 그대로 앱 안에서 연다.

#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

// ---- 트윅 설정(CafeTweakSettings) 연동 ------------------------------------
// 설정 값은 NSUserDefaults 의 "CafeTweak.*" 키(기본값: 켜짐). 앱이 시작될 때 한 번 읽는다.
// 시작할 때 휘발성 도메인 "CafeTweakLoaded" 에 자기 이름/버전을 기록해, 설정 화면이 설치 여부를 보여 준다.
static BOOL CTPrefOn(NSString *key) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return v ? [v boolValue] : YES;
}

static void CTRegister(NSString *name, NSString *version) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *m = [[d volatileDomainForName:@"CafeTweakLoaded"] mutableCopy] ?: [NSMutableDictionary dictionary];
    m[name] = version;
    [d setVolatileDomain:m forName:@"CafeTweakLoaded"];
}

// ---- 후킹 도우미 -------------------------------------------------------

static NSMutableDictionary<NSString *, NSValue *> *gOrig;

static NSString *KeyFor(Class cls, SEL sel) {
    return [NSString stringWithFormat:@"%p|%s", (void *)cls, sel_getName(sel)];
}

static IMP OrigFor(id self, SEL sel) {
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
        NSValue *v = gOrig[KeyFor(c, sel)];
        if (v) return (IMP)[v pointerValue];
    }
    return NULL;
}

static BOOL AncestorHooked(Class cls, SEL sel) {
    for (Class c = class_getSuperclass(cls); c; c = class_getSuperclass(c)) {
        if (gOrig[KeyFor(c, sel)]) return YES;
    }
    return NO;
}

static void Hook(Class cls, SEL sel, IMP imp) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    if (gOrig[KeyFor(cls, sel)] || AncestorHooked(cls, sel)) return;
    gOrig[KeyFor(cls, sel)] = [NSValue valueWithPointer:(void *)method_getImplementation(m)];
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, imp);
    }
}

// ---- 링크: SFSafariViewController -> 기본 브라우저 ------------------------

static const void *kSFURLKey = &kSFURLKey;
static Class gSFClass;

static BOOL ShouldOpenExternally(NSURL *u) {
    NSString *scheme = u.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return NO;
    NSString *h = u.host.lowercaseString;
    // 카페 안 페이지, 네이버 로그인/결제 등 네이버 도메인은 앱 안에서 그대로 연다.
    if ([h isEqualToString:@"naver.com"] || [h hasSuffix:@".naver.com"]) return NO;
    return h.length > 0;
}

static id H_sfInitURL(id self, SEL _cmd, NSURL *url) {
    IMP orig = OrigFor(self, _cmd);
    id r = orig ? ((id (*)(id, SEL, id))orig)(self, _cmd, url) : nil;
    if (r && url) objc_setAssociatedObject(r, kSFURLKey, url, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return r;
}

static id H_sfInitURLConfig(id self, SEL _cmd, NSURL *url, id config) {
    IMP orig = OrigFor(self, _cmd);
    id r = orig ? ((id (*)(id, SEL, id, id))orig)(self, _cmd, url, config) : nil;
    if (r && url) objc_setAssociatedObject(r, kSFURLKey, url, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return r;
}

static void H_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, void (^completion)(void)) {
    if (gSFClass && [vc isKindOfClass:gSFClass]) {
        NSURL *u = objc_getAssociatedObject(vc, kSFURLKey);
        if (u && ShouldOpenExternally(u)) {
            [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
            if (completion) completion();
            return;
        }
    }
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, BOOL, id))orig)(self, _cmd, vc, animated, completion);
}

// ---- 링크: 앱 자체 웹 화면(CafeInAppWebViewController) -> 기본 브라우저 ----------
// URL 을 알 수 없으므로, 화면이 뜬 직후 안의 WKWebView 가 로드하는 주소를 확인해 외부 주소면
// 기본 브라우저로 열고 그 화면을 닫는다.

static Class gInAppClass;

static void DismissInApp(UIViewController *vc) {
    UINavigationController *nav = vc.navigationController;
    if (nav && nav.presentingViewController && nav.viewControllers.firstObject == vc) {
        [nav dismissViewControllerAnimated:NO completion:nil];
    } else if (nav && nav.viewControllers.count > 1) {
        [nav popViewControllerAnimated:NO];
    } else if (vc.presentingViewController) {
        [vc dismissViewControllerAnimated:NO completion:nil];
    }
}

static void FindWebViews(UIView *v, NSMutableArray<WKWebView *> *out) {
    if ([v isKindOfClass:[WKWebView class]] && out.count < 3) [out addObject:(WKWebView *)v];
    for (UIView *s in v.subviews) FindWebViews(s, out);
}

static void PollInApp(__weak UIViewController *wvc, int tries) {
    UIViewController *vc = wvc;
    if (!vc || tries <= 0) return;
    NSMutableArray<WKWebView *> *webs = [NSMutableArray array];
    if (vc.isViewLoaded) FindWebViews(vc.view, webs);
    NSURL *u = webs.firstObject.URL;
    if (u && ![u.absoluteString isEqualToString:@"about:blank"] && u.host.length) {
        if (ShouldOpenExternally(u)) {
            [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
            DismissInApp(vc);
        }
        return;   // 주소가 확정되면 한 번만 판단한다.
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        PollInApp(wvc, tries - 1);
    });
}

static void H_inAppWillAppear(id self, SEL _cmd, BOOL animated) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    static const void *kPolled = &kPolled;
    if (objc_getAssociatedObject(self, kPolled)) return;
    objc_setAssociatedObject(self, kPolled, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PollInApp(self, 100);   // 최대 약 5초
}

// ---- 적용 --------------------------------------------------------------

__attribute__((constructor)) static void CafeLinkInit(void) {
    gOrig = [NSMutableDictionary dictionary];
    CTRegister(@"link", @"0.2.0");
    if (!CTPrefOn(@"CafeTweak.link")) return;
    gSFClass = NSClassFromString(@"SFSafariViewController");
    if (gSFClass) {
        Hook(gSFClass, @selector(initWithURL:), (IMP)H_sfInitURL);
        Hook(gSFClass, @selector(initWithURL:configuration:), (IMP)H_sfInitURLConfig);
        Hook([UIViewController class], @selector(presentViewController:animated:completion:), (IMP)H_present);
    }
    gInAppClass = NSClassFromString(@"CafeAppCommon.CafeInAppWebViewController");
    if (!gInAppClass) gInAppClass = NSClassFromString(@"_TtC13CafeAppCommon26CafeInAppWebViewController");
    if (gInAppClass) Hook(gInAppClass, @selector(viewWillAppear:), (IMP)H_inAppWillAppear);
}
