// CafeNoAds 0.9.0 - 네이버 카페 iOS 앱의 광고를 숨기고, 광고가 있던 자리를 접는다.
// Substrate 없이 Objective-C 런타임만 사용한다 (사이드로딩 주입 / 탈옥 트윅 공용).
//
// 이 파일은 배포했던 0.7.6 + 글 화면 광고 모듈(0.7.7) 을 하나로 합쳐 다시 정리한 소스다.
// (0.7.6 원본 소스는 작업 환경이 초기화되면서 사라져, 0.5 소스에 이후 변경을 다시 적용했다.)
//
// 화면별 처리:
//  - 광고 요청 차단:               광고 서버(*.veta.naver.com) 요청을 앱 안에서 실패시킨다. 앱이 광고 실패로 판단해
//                                  스스로 공백을 접는다 (카페 홈 / 진입 화면 / 가입한 카페 목록).
//  - 목록 셀(게시글 목록):         셀의 자기 크기 계산 결과 / delegate 의 행 높이를 0.01pt 로.
//  - 카페 홈(CompositionalLayout): 광고 셀이 있는 섹션을 0.01pt 짜리 섹션으로 대체 (프로모션 배너 포함).
//  - 카페 진입 화면(일반 UIView):  광고 뷰 하위의 "높이 제약" 상수를 0 으로.
//  - 글 화면(WKWebView):           광고 요소를 display:none 하는 CSS 를 세 경로로 주입.
// layoutSubviews 후킹 / 프레임 강제 변경 / contentInset 변경은 하지 않는다 (앱의 sticky 계산이 깨진다).
//
// 설정: CafeTweakSettings 의 "광고 제거"(CafeTweak.ads) / "글 화면 광고 숨기기"(CafeTweak.webAds) 스위치를 따른다.
//       (없으면 둘 다 켜짐. 앱 시작 시 한 번 읽으므로 바꾼 뒤에는 앱을 다시 실행해야 한다.)
//
// 진단 빌드: -DCNA_DIAG=1 로 컴파일하면 스크린샷을 찍을 때 현재 화면 정보를 클립보드로 복사한다.
// 대상 클래스명은 앱 바이너리의 __objc_classname 에서 확인한 것만 사용한다.

#ifndef CNA_DIAG
#define CNA_DIAG 0
#endif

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

static const CGFloat kCollapsedHeight = 0.01;

// ---- 대상 클래스 -------------------------------------------------------

static NSArray<NSString *> *AdClassNames(void) {
    return @[
        // 배너
        @"_TtC9NaverCafe15GFPADBannerView",
        @"_TtC9NaverCafe29GFPADBannerCollectionViewCell",
        // 피드/목록 사이 광고 셀
        @"_TtC9NaverCafe26GFPInfiniteAdTableViewCell",
        @"_TtC9NaverCafe31GFPInfiniteAdCollectionViewCell",
        @"_TtC9NaverCafe37GFPCommonInfiniteAdCollectionViewCell",
        @"_TtC9NaverCafe31GFPCommunicationAdTableViewCell",
        @"_TtC9NaverCafe36GFPCommunicationAdCollectionViewCell",
        @"_TtC9NaverCafe24FeedAdCollectionViewCell",
        // 카페 홈 내부 프로모션 배너
        @"_TtC9NaverCafe46SectionHomeInternalPromotionCollectionViewCell",
        // 공유 광고
        @"_TtC9NaverCafe27GFPShareAdvertTableViewCell",
        @"_TtC9NaverCafe24InCafeGFPShareAdvertView",
        // 광고 SDK 뷰
        @"GFPBannerView",
        @"GFPNDABannerView",
        @"GFPNativeAdView",
        @"GFPNativeSimpleAdView",
        @"GFPNDASlotView",
        @"GFPRemindBannerView",
    ];
}

// ---- 후킹 도우미 -------------------------------------------------------

static NSMutableDictionary<NSString *, NSValue *> *gOrig;

static NSString *KeyFor(Class cls, SEL sel) {
    return [NSString stringWithFormat:@"%p|%s", (void *)cls, sel_getName(sel)];
}

// self 의 클래스 계층에서 가장 가까운, 후킹된 클래스의 원본 구현을 찾는다.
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

// ---- 교체 구현: 숨김 ---------------------------------------------------

// 앱이 숨김을 해제하려 해도 항상 숨김으로 유지한다.
static void H_setHidden(id self, SEL _cmd, BOOL hidden) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, YES);
}

static void CollapseEntryAdSoon(UIView *v);

static void H_didMoveToSuperview(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    [(UIView *)self setHidden:YES];
}

static void H_didMoveToWindow(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    [(UIView *)self setHidden:YES];
    CollapseEntryAdSoon(self);
}

// ---- 교체 구현: 셀 높이 축소 (셀 전용) ---------------------------------

static CGSize H_cellSizeThatFits(id self, SEL _cmd, CGSize size) {
    return CGSizeMake(size.width, kCollapsedHeight);
}

static CGSize H_cellSystemLayoutSize(id self, SEL _cmd, CGSize target, UILayoutPriority h, UILayoutPriority v) {
    return CGSizeMake(target.width, kCollapsedHeight);
}

static id H_preferredAttributes(id self, SEL _cmd, UICollectionViewLayoutAttributes *attrs) {
    IMP orig = OrigFor(self, _cmd);
    id r = orig ? ((id (*)(id, SEL, id))orig)(self, _cmd, attrs) : attrs;
    UICollectionViewLayoutAttributes *x = [r copy];
    CGRect f = x.frame;
    f.size.height = kCollapsedHeight;
    x.frame = f;
    return x;
}


// ---- 웹(글 화면): 광고 요소를 CSS 로 숨긴다 ------------------------------
// 선택자는 진단에서 실제로 확인된 값: article_end_profit_share(+ _tgtLREC iframe), article_end_bottom_tgtLREC,
// comment_comm_ad, iframe[title=AD/광고], .adtype_article, .banner_add(수리 배너 등), .postend-feed-ad(글 아래 피드 광고),
// data-nlog-area="ad.*".
// 스크립트 등록이 실패하는 환경을 대비해 (1) 웹뷰 생성 시 (2) 로드 직전 (3) 로드 후 직접 실행, 세 경로로 적용한다.
// 광고 숨김 CSS 는 중복 삽입되지 않는다(data-cafenoads).

static NSString *WebAdScript(void) {
    // 문서 시작 시점에는 head/documentElement 가 아직 없을 수 있어, 생길 때까지 기다렸다가 넣고
    // DOMContentLoaded / load 때도 한 번씩 다시 확인한다 (이미 있으면 아무것도 하지 않는다).
    return @"(function(){try{"
    "if(!/(^|\\.)cafe\\.naver\\.com$/.test(location.hostname))return;"
    "var css='#article_end_profit_share,#comment_comm_ad,[id$=\"_tgtLREC\"],iframe[title=\"AD\"],iframe[title=\"광고\"],"
    ".adtype_article,.banner_add,.postend-feed-ad,[class*=\"postend-feed-ad\"],[data-nlog-area^=\"ad.\"],"
    "div:has(>iframe[id$=\"_tgtLREC\"]){display:none!important}';"
    "function add(){if(document.querySelector('style[data-cafenoads]'))return true;"
    "var p=document.head||document.documentElement;if(!p)return false;"
    "var s=document.createElement('style');s.setAttribute('data-cafenoads','1');s.textContent=css;p.appendChild(s);return true;}"
    "if(!add()){var mo=new MutationObserver(function(){if(add())mo.disconnect();});"
    "mo.observe(document,{childList:true,subtree:true});}"
    "document.addEventListener('DOMContentLoaded',add);window.addEventListener('load',add);"
    "}catch(e){}})();";
}

static void EnsureWebScripts(WKUserContentController *ucc) {
    @try {
        if (!ucc) return;
        for (WKUserScript *u in ucc.userScripts) {
            if ([u.source containsString:@"data-cafenoads"]) return;
        }
        [ucc addUserScript:[[WKUserScript alloc] initWithSource:WebAdScript()
                                                 injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
        [ucc addUserScript:[[WKUserScript alloc] initWithSource:WebAdScript()
                                                 injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
    } @catch (NSException *e) {}
}

// 로드 후 직접 실행: 스크립트 등록이 안 먹었더라도 같은 문서에서 CSS 가 적용되도록 몇 번 시도한다.
static void RunWebAdScriptLater(WKWebView *web) {
    __weak WKWebView *w = web;
    for (NSNumber *d in @[@0.4, @1.2, @2.5, @5.0, @9.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            WKWebView *x = w;
            if (x) [x evaluateJavaScript:WebAdScript() completionHandler:nil];
        });
    }
}

// 부모/자식 클래스를 둘 다 걸어도 재귀하지 않도록, 훅마다 자기 원본 구현을 블록에 담는다.
static void HookBlock(Class c, SEL s, id (^make)(IMP orig)) {
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    IMP imp = imp_implementationWithBlock(make(orig));
    if (!class_addMethod(c, s, imp, method_getTypeEncoding(m))) method_setImplementation(m, imp);
}

static void HookWebClass(Class c) {
    HookBlock(c, @selector(initWithFrame:configuration:), ^id(IMP orig) {
        return ^id(id self, CGRect f, WKWebViewConfiguration *cfg) {
            EnsureWebScripts(cfg.userContentController);
            return ((id (*)(id, SEL, CGRect, id))orig)(self, @selector(initWithFrame:configuration:), f, cfg);
        };
    });
    HookBlock(c, @selector(loadRequest:), ^id(IMP orig) {
        return ^id(id self, NSURLRequest *req) {
            EnsureWebScripts(((WKWebView *)self).configuration.userContentController);
            id r = ((id (*)(id, SEL, id))orig)(self, @selector(loadRequest:), req);
            RunWebAdScriptLater(self);
            return r;
        };
    });
}

// ---- 카페 홈: CompositionalLayout 의 광고 섹션을 접는다 -------------------
// 광고 셀이 layoutAttributes 를 받을 때 (레이아웃, 섹션 번호)를 기록하고, 레이아웃의
// sectionProvider 를 감싸서 그 섹션만 0.01pt 높이의 섹션으로 바꿔 돌려준다.
// 기록은 셀이 화면에서 빠져도 유지한다 (아래 SectionIsAd 참고).

static const void *kAdSectionsKey = &kAdSectionsKey;

static NSCollectionLayoutSection *CollapsedSection(void) {
    NSCollectionLayoutSize *sz = [NSCollectionLayoutSize
        sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1.0]
               heightDimension:[NSCollectionLayoutDimension absoluteDimension:kCollapsedHeight]];
    NSCollectionLayoutItem *item = [NSCollectionLayoutItem itemWithLayoutSize:sz];
    NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:sz subitems:@[item]];
    return [NSCollectionLayoutSection sectionWithGroup:group];
}

static const void *kAdSectionCountKey = &kAdSectionCountKey;

// 섹션 번호는 데이터가 바뀌면 달라질 수 있다. 번호가 낡았을 때 엉뚱한 섹션(게시글)을 접으면 글이 겹쳐 보이므로 확인한다.
//  - 섹션 수가 기록할 때와 달라졌으면 모든 기록을 버린다.
//  - 기록된 셀이 화면에 있는데 그 셀의 현재 섹션이 다르면 그 기록을 버린다.
// 셀이 화면 밖으로 나가(재사용 대기) 있어도 접힘은 유지한다. 해제하면 스크롤할 때마다 레이아웃이 흔들려 셀이 겹친다.
static BOOL SectionIsAd(UICollectionViewLayout *layout, NSInteger idx) {
    NSMapTable<NSNumber *, UIView *> *t = objc_getAssociatedObject(layout, kAdSectionsKey);
    if (!t) return NO;
    UICollectionView *cv = layout.collectionView;
    if (cv) {
        NSNumber *stored = objc_getAssociatedObject(layout, kAdSectionCountKey);
        if (stored && stored.integerValue != cv.numberOfSections) {
            [t removeAllObjects];
            objc_setAssociatedObject(layout, kAdSectionCountKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return NO;
        }
    }
    UIView *cell = [t objectForKey:@(idx)];
    if (!cell) return NO;
    if (cv && cell.superview && [cell isKindOfClass:[UICollectionViewCell class]]) {
        NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)cell];
        if (ip && ip.section != idx) { [t removeObjectForKey:@(idx)]; return NO; }
    }
    return YES;
}

typedef NSCollectionLayoutSection *(^SectionProviderBlock)(NSInteger, id);

static id WrapProvider(id layout, id provider) {
    if (!provider) return provider;
    SectionProviderBlock inner = provider;
    __weak UICollectionViewLayout *weakLayout = layout;
    SectionProviderBlock wrapped = ^NSCollectionLayoutSection *(NSInteger idx, id env) {
        UICollectionViewLayout *l = weakLayout;
        if (l && SectionIsAd(l, idx)) return CollapsedSection();
        return inner(idx, env);
    };
    return [wrapped copy];
}

static __thread BOOL gInProviderInit;  // initWithSectionProvider: 가 내부에서 다른 init 을 부르는 경우 이중 감싸기 방지

static id H_initProvider(id self, SEL _cmd, id provider) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return nil;
    if (gInProviderInit) return ((id (*)(id, SEL, id))orig)(self, _cmd, provider);
    gInProviderInit = YES;
    id r = ((id (*)(id, SEL, id))orig)(self, _cmd, WrapProvider(self, provider));
    gInProviderInit = NO;
    return r;
}

static id H_initProviderConfig(id self, SEL _cmd, id provider, id config) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return nil;
    if (gInProviderInit) return ((id (*)(id, SEL, id, id))orig)(self, _cmd, provider, config);
    gInProviderInit = YES;
    id r = ((id (*)(id, SEL, id, id))orig)(self, _cmd, WrapProvider(self, provider), config);
    gInProviderInit = NO;
    return r;
}

static void RegisterAdCell(UIView *cell, NSInteger section) {
    UIView *p = cell.superview;
    while (p && ![p isKindOfClass:[UICollectionView class]]) p = p.superview;
    UICollectionViewLayout *layout = ((UICollectionView *)p).collectionViewLayout;
    if (![layout isKindOfClass:[UICollectionViewCompositionalLayout class]]) return;

    NSMapTable<NSNumber *, UIView *> *t = objc_getAssociatedObject(layout, kAdSectionsKey);
    if (!t) {
        t = [NSMapTable strongToWeakObjectsMapTable];
        objc_setAssociatedObject(layout, kAdSectionsKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([t objectForKey:@(section)] == cell) return;  // 이미 기록됨 (무한 갱신 방지)
    // 같은 셀이 다른 섹션에 다시 나타났다면 예전 기록은 지운다.
    for (NSNumber *k in [[t keyEnumerator] allObjects]) {
        if ([t objectForKey:k] == cell) [t removeObjectForKey:k];
    }
    [t setObject:cell forKey:@(section)];
    objc_setAssociatedObject(layout, kAdSectionCountKey, @(((UICollectionView *)p).numberOfSections), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [layout invalidateLayout];
}

static void H_applyLayoutAttributes(id self, SEL _cmd, UICollectionViewLayoutAttributes *attrs) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, attrs);
    NSInteger section = attrs.indexPath.section;
    UIView *cell = self;
    dispatch_async(dispatch_get_main_queue(), ^{ RegisterAdCell(cell, section); });
}

// ---- 카페 진입 화면: 일반 UIView 형태의 광고 뷰를 접는다 --------------------
// 이 뷰는 고정 높이(84) 로 자리를 차지한다. 뷰 자신과 하위 뷰의 "높이 == 상수" 제약의 상수를 0 으로 바꾼다.
// (프레임/레이아웃 패스에는 개입하지 않는다.)

static Class gEntryAdClass;  // InCafeGFPShareAdvertView

static void CollectSubtree(UIView *v, NSHashTable *set) {
    [set addObject:v];
    for (UIView *s in v.subviews) CollectSubtree(s, set);
}

static void CollapseHeights(UIView *v) {
    NSHashTable *tree = [NSHashTable weakObjectsHashTable];
    CollectSubtree(v, tree);
    NSMutableArray<UIView *> *holders = [NSMutableArray arrayWithArray:tree.allObjects];
    UIView *p = v.superview;
    for (int i = 0; p && i < 3; i++, p = p.superview) [holders addObject:p];
    BOOL changed = NO;
    for (UIView *h in holders) {
        for (NSLayoutConstraint *c in h.constraints) {
            if (c.firstAttribute != NSLayoutAttributeHeight || c.secondItem) continue;
            if (![tree containsObject:c.firstItem] || c.constant == 0) continue;
            c.constant = 0;
            changed = YES;
        }
    }
    if (changed) [v.superview setNeedsLayout];
}

static void CollapseEntryAdSoon(UIView *v) {
    if (!gEntryAdClass || ![v isKindOfClass:gEntryAdClass]) return;
    dispatch_async(dispatch_get_main_queue(), ^{ CollapseHeights(v); });
}

static void H_entryUpdateConstraints(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    CollapseHeights(self);
}

// 광고 뷰 일반(셀이 아닌 것): 제약이 갱신될 때마다 높이 제약을 0 으로 유지한다.
static void H_adUpdateConstraints(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    CollapseHeights(self);
}

// 앱이 나중에 높이를 다시 키우려 해도(광고 로드 완료 시 등) 0 으로 유지한다.
// 높이 제약은 광고 뷰 자신이 아니라 그 안쪽 뷰(GFPNativeSimpleAdView 등)에 걸려 있을 수 있어 조상까지 확인한다.
static BOOL InEntryAd(id item) {
    if (!gEntryAdClass || ![item isKindOfClass:[UIView class]]) return NO;
    int i = 0;
    for (UIView *v = item; v && i < 8; v = v.superview, i++) {
        if ([v isKindOfClass:gEntryAdClass]) return YES;
    }
    return NO;
}

static void H_setConstant(id self, SEL _cmd, CGFloat constant) {
    NSLayoutConstraint *c = self;
    if (gEntryAdClass && c.firstAttribute == NSLayoutAttributeHeight && !c.secondItem && InEntryAd(c.firstItem)) {
        constant = 0;
    }
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, constant);
}

// ---- 가입한 카페 목록: 앱이 delegate 로 행 높이를 정하는 광고 행을 접는다 -------
// 0.5 진단: 광고 행(GFPShareAdvertTableViewCell 85pt, GFPInfiniteAdTableViewCell 397pt)의 높이를
// tableView:heightForRowAtIndexPath: 가 고정값으로 돌려줘서 공백이 남았다.
// 셀이 dequeue 될 때 (뷰, indexPath) 가 광고인지 기록하고, 기록이 바뀌면 높이를 다시 묻게 한 뒤,
// delegate 의 높이/크기 응답을 광고 행이면 0.01 로 바꾼다. (앱 코드를 직접 건드리지 않는다.)
// 기록은 dequeue 때마다 갱신되므로, 데이터가 밀려 index 가 바뀌어도 곧 바로잡힌다.

static const void *kAdPathsKey = &kAdPathsKey;
static NSMutableArray<Class> *gAdCellClasses;
static NSMutableString *gHookNote;

static BOOL IsAdCell(id cell) {
    for (Class c in gAdCellClasses) if ([cell isKindOfClass:c]) return YES;
    return NO;
}

static BOOL IsAdPath(UIScrollView *sv, NSIndexPath *ip) {
    NSMutableSet *set = objc_getAssociatedObject(sv, kAdPathsKey);
    return ip && set && [set containsObject:ip];
}

static CGFloat H_heightForRow(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    IMP orig = OrigFor(self, _cmd);
    CGFloat h = orig ? ((CGFloat (*)(id, SEL, id, id))orig)(self, _cmd, tv, ip) : 0;
    return IsAdPath(tv, ip) ? kCollapsedHeight : h;
}

static CGSize H_sizeForItem(id self, SEL _cmd, UICollectionView *cv, id layout, NSIndexPath *ip) {
    IMP orig = OrigFor(self, _cmd);
    CGSize s = orig ? ((CGSize (*)(id, SEL, id, id, id))orig)(self, _cmd, cv, layout, ip) : CGSizeMake(0, 0);
    return IsAdPath(cv, ip) ? CGSizeMake(s.width, kCollapsedHeight) : s;
}

// delegate 가 프록시일 수 있어서, 메서드가 없으면 forwardingTarget 의 클래스를 후킹한다.
static void HookDelegateFor(id delegate, SEL sel, IMP imp) {
    if (!delegate) return;
    Class cls = object_getClass(delegate);
    if (!class_getInstanceMethod(cls, sel)) {
        id t = [delegate respondsToSelector:@selector(forwardingTargetForSelector:)]
            ? [delegate forwardingTargetForSelector:sel] : nil;
        if (!t) {
            [gHookNote appendFormat:@"  %s: %@ 에 구현도 forwardingTarget 도 없음\n", sel_getName(sel), NSStringFromClass(cls)];
            return;
        }
        cls = object_getClass(t);
        if (!class_getInstanceMethod(cls, sel)) return;
    }
    if (!gHookNote) gHookNote = [NSMutableString string];
    Hook(cls, sel, imp);
    [gHookNote appendFormat:@"  %s -> %@\n", sel_getName(sel), NSStringFromClass(cls)];
}

static void RequeryHeights(UIScrollView *sv) {
    if ([sv isKindOfClass:[UITableView class]]) {
        UITableView *tv = (UITableView *)sv;
        [UIView performWithoutAnimation:^{ [tv beginUpdates]; [tv endUpdates]; }];
    } else if ([sv isKindOfClass:[UICollectionView class]]) {
        [((UICollectionView *)sv).collectionViewLayout invalidateLayout];
    }
}

static void NoteDequeued(UIScrollView *sv, NSIndexPath *ip, BOOL isAd) {
    if (!ip) return;
    NSMutableSet *set = objc_getAssociatedObject(sv, kAdPathsKey);
    BOOL was = set && [set containsObject:ip];
    if (isAd == was) return;
    if (!set) {
        set = [NSMutableSet set];
        objc_setAssociatedObject(sv, kAdPathsKey, set, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (isAd) [set addObject:ip]; else [set removeObject:ip];
    __weak UIScrollView *weakSV = sv;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIScrollView *s = weakSV;
        if (!s) return;
        if ([s isKindOfClass:[UITableView class]]) {
            HookDelegateFor(((UITableView *)s).delegate, @selector(tableView:heightForRowAtIndexPath:), (IMP)H_heightForRow);
        } else if ([s isKindOfClass:[UICollectionView class]]) {
            id d = ((UICollectionView *)s).delegate;
            if ([d respondsToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)]) {
                HookDelegateFor(d, @selector(collectionView:layout:sizeForItemAtIndexPath:), (IMP)H_sizeForItem);
            }
        }
        RequeryHeights(s);
    });
}

static id H_dequeue(id self, SEL _cmd, NSString *ident, NSIndexPath *ip) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return nil;
    id cell = ((id (*)(id, SEL, id, id))orig)(self, _cmd, ident, ip);
    NoteDequeued(self, ip, IsAdCell(cell));
    return cell;
}

// ---- 광고 요청 차단 ----------------------------------------------------
// 광고 서버(*.veta.naver.com) 요청을 앱 안에서 실패시킨다. 앱은 광고 로드 실패로 보고 자기 레이아웃을 스스로 접는다.
// (광고 차단 VPN 을 켠 상태와 같은 결과 — 레이아웃을 건드리지 않으므로 필독/추천글 탭 등은 그대로다.)
// 공유 세션 / NSURLConnection 은 registerClass 로, 앱이 만드는 NSURLSession 은 구성에 프로토콜을 끼워 넣어 처리한다.

static NSMutableOrderedSet<NSString *> *gHostsSeen;   // 진단용: 앱이 접속을 시도한 호스트
static NSUInteger gBlockedCount;

static BOOL IsAdHost(NSString *h) {
    h = h.lowercaseString;
    return [h isEqualToString:@"veta.naver.com"] || [h hasSuffix:@".veta.naver.com"];
}

@interface CNABlockProtocol : NSURLProtocol
@end

@implementation CNABlockProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSString *h = request.URL.host;
    if (!h.length) return NO;
    BOOL ad = IsAdHost(h);
    @synchronized ([CNABlockProtocol class]) {
        if (!gHostsSeen) gHostsSeen = [NSMutableOrderedSet orderedSet];
        if (gHostsSeen.count < 60) [gHostsSeen addObject:ad ? [h stringByAppendingString:@" [차단]"] : h];
    }
    return ad;
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    @synchronized ([CNABlockProtocol class]) { gBlockedCount++; }
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                                       code:NSURLErrorCannotConnectToHost
                                                                   userInfo:@{NSURLErrorFailingURLErrorKey: self.request.URL ?: [NSURL URLWithString:@""]}]];
}
- (void)stopLoading {}
@end

static NSURLSessionConfiguration *WithBlock(NSURLSessionConfiguration *cfg) {
    if (!cfg) return cfg;
    NSArray *cur = cfg.protocolClasses ?: @[];
    if (![cur containsObject:[CNABlockProtocol class]]) {
        cfg.protocolClasses = [@[[CNABlockProtocol class]] arrayByAddingObjectsFromArray:cur];
    }
    return cfg;
}

static id H_sessionCfg(id self, SEL _cmd, NSURLSessionConfiguration *cfg) {
    IMP orig = OrigFor(self, _cmd);
    return orig ? ((id (*)(id, SEL, id))orig)(self, _cmd, WithBlock(cfg)) : nil;
}

static id H_sessionCfgDelQ(id self, SEL _cmd, NSURLSessionConfiguration *cfg, id delegate, id queue) {
    IMP orig = OrigFor(self, _cmd);
    return orig ? ((id (*)(id, SEL, id, id, id))orig)(self, _cmd, WithBlock(cfg), delegate, queue) : nil;
}

// ---- 진단: 스크린샷을 찍으면 화면 정보를 클립보드로 복사 ----------------

static UIViewController *TopVC(UIViewController *vc) {
    for (int i = 0; vc && i < 20; i++) {
        if (vc.presentedViewController) vc = vc.presentedViewController;
        else if ([vc isKindOfClass:[UINavigationController class]]) vc = ((UINavigationController *)vc).topViewController ?: vc;
        else if ([vc isKindOfClass:[UITabBarController class]]) vc = ((UITabBarController *)vc).selectedViewController ?: vc;
        else break;
        if ([vc isKindOfClass:[UINavigationController class]] && !((UINavigationController *)vc).topViewController) break;
    }
    return vc;
}

static NSString *Describe(UIView *v) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@[%.0fx%.0f%@]",
        NSStringFromClass([v class]), v.bounds.size.width, v.bounds.size.height, v.hidden ? @",hidden" : @""];
    if ([v isKindOfClass:[UICollectionView class]]) {
        UICollectionView *cv = (UICollectionView *)v;
        id d = cv.delegate;
        [s appendFormat:@"{layout=%@ delegate=%@ sizeForItem=%d}", NSStringFromClass([cv.collectionViewLayout class]),
            d ? NSStringFromClass([d class]) : @"nil",
            [d respondsToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)]];
    } else if ([v isKindOfClass:[UITableView class]]) {
        UITableView *tv = (UITableView *)v;
        id d = tv.delegate;
        [s appendFormat:@"{delegate=%@ heightForRow=%d}", d ? NSStringFromClass([d class]) : @"nil",
            [d respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)]];
    }
    return s;
}

static BOOL IsStockClass(NSString *n) {
    if ([n hasPrefix:@"_Tt"]) return NO;  // Swift 앱 클래스는 대상에 포함
    return [n hasPrefix:@"UI"] || [n hasPrefix:@"WK"] || [n hasPrefix:@"CA"] ||
           [n hasPrefix:@"NS"] || [n hasPrefix:@"_"];
}

// 목록(컬렉션/테이블)의 보이는 셀을 위에서부터 클래스와 실제 높이로 나열한다.
static NSString *ListSummary(UIView *v) {
    UIScrollView *sv0 = (UIScrollView *)v;
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@ inset=%@ adjusted=%@ offset=%@\n", Describe(v),
        NSStringFromUIEdgeInsets(sv0.contentInset), NSStringFromUIEdgeInsets(sv0.adjustedContentInset),
        NSStringFromCGPoint(sv0.contentOffset)];
    NSArray<UIView *> *cells = nil;
    if ([v isKindOfClass:[UICollectionView class]]) cells = ((UICollectionView *)v).visibleCells;
    else cells = ((UITableView *)v).visibleCells;
    cells = [cells sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return a.frame.origin.y < b.frame.origin.y ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSUInteger n = 0;
    for (UIView *c in cells) {
        if (n++ >= 14) break;
        NSIndexPath *ip = [v isKindOfClass:[UICollectionView class]]
            ? [(UICollectionView *)v indexPathForCell:(UICollectionViewCell *)c]
            : [(UITableView *)v indexPathForCell:(UITableViewCell *)c];
        [s appendFormat:@"    %ld/%ld %@ y=%.0f %.0fx%.0f%@\n", (long)ip.section, (long)ip.item,
            NSStringFromClass([c class]), c.frame.origin.y, c.frame.size.width, c.frame.size.height,
            c.hidden ? @" hidden" : @""];
    }
    return s;
}

static NSMutableArray<NSString *> *gHits, *gWide, *gLists, *gLayout;
static NSMutableArray<WKWebView *> *gWebs;

// 진입 화면 광고 뷰의 레이아웃 정보: 위치, 관련 제약, 형제 뷰. (접기가 실패했을 때 원인 확인용)
static NSString *LayoutInfo(UIView *v) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@ frame=%@ autoresizeMask=%d\n",
        Describe(v), NSStringFromCGRect(v.frame), v.translatesAutoresizingMaskIntoConstraints];
    NSHashTable *tree = [NSHashTable weakObjectsHashTable];
    CollectSubtree(v, tree);
    NSMutableArray<UIView *> *holders = [NSMutableArray arrayWithArray:tree.allObjects];
    UIView *p = v.superview;
    for (int i = 0; p && i < 3; i++, p = p.superview) [holders addObject:p];
    int n = 0;
    for (UIView *h in holders) {
        for (NSLayoutConstraint *c in h.constraints) {
            if (![tree containsObject:c.firstItem] && ![tree containsObject:c.secondItem]) continue;
            if (n++ >= 16) break;
            NSString *d = c.description;
            [s appendFormat:@"    C(prio %.0f) %@\n", c.priority, d.length > 170 ? [d substringToIndex:170] : d];
        }
    }
    [s appendFormat:@"    constraints shown: %d\n    siblings:\n", n];
    for (UIView *sib in v.superview.subviews) {
        [s appendFormat:@"      %@ %@", Describe(sib), NSStringFromCGRect(sib.frame)];
        if ([sib isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)sib;
            [s appendFormat:@" inset=%@ offset=%@", NSStringFromUIEdgeInsets(sv.contentInset), NSStringFromCGPoint(sv.contentOffset)];
        }
        [s appendString:@"\n"];
    }
    return s;
}

static void Walk(UIView *v, NSMutableArray<UIView *> *chain, NSRegularExpression *rx, CGFloat screenW) {
    NSString *name = NSStringFromClass([v class]);
    BOOL match = [rx firstMatchInString:name options:0 range:NSMakeRange(0, name.length)] != nil;
    if (match && gHits.count < 60) {
        NSMutableArray *parts = [NSMutableArray array];
        NSUInteger start = chain.count > 7 ? chain.count - 7 : 0;
        for (NSUInteger i = start; i < chain.count; i++) [parts addObject:Describe(chain[i])];
        [parts addObject:[@"**" stringByAppendingString:Describe(v)]];
        [gHits addObject:[parts componentsJoinedByString:@" > "]];
    }
    if (gEntryAdClass && [v isKindOfClass:gEntryAdClass] && gLayout.count < 2) [gLayout addObject:LayoutInfo(v)];
    if ([v isKindOfClass:[WKWebView class]] && gWebs.count < 3) [gWebs addObject:(WKWebView *)v];
    if (([v isKindOfClass:[UICollectionView class]] || [v isKindOfClass:[UITableView class]]) &&
        v.bounds.size.height > 200 && gLists.count < 6) {
        [gLists addObject:ListSummary(v)];
    }
    // 폭이 화면 90% 이상이고 높이가 40~160 인 "앱 자체 클래스" 뷰 (배너 모양)
    CGSize sz = v.bounds.size;
    if (!match && gWide.count < 40 && sz.width >= screenW * 0.9 && sz.height >= 40 && sz.height <= 160 &&
        !IsStockClass(name) && !v.hidden) {
        NSMutableArray *parts = [NSMutableArray array];
        NSUInteger start = chain.count > 4 ? chain.count - 4 : 0;
        for (NSUInteger i = start; i < chain.count; i++) [parts addObject:NSStringFromClass([chain[i] class])];
        [parts addObject:[@"**" stringByAppendingString:Describe(v)]];
        [gWide addObject:[parts componentsJoinedByString:@" > "]];
    }
    [chain addObject:v];
    for (UIView *sub in v.subviews) Walk(sub, chain, rx, screenW);
    [chain removeLastObject];
}

// 웹뷰 안의 광고 후보 요소 / iframe / 요청 호스트를 수집하는 JS (읽기 전용, 페이지를 바꾸지 않는다).
static NSString *ProbeJS(void) {
    return @"(function(){try{"
    "var W=window.innerWidth,o={url:location.href.split('?')[0],w:W,injected:!!document.querySelector('style[data-cafenoads]'),ad:[],wide:[],iframes:[],hosts:{}};"
    "function d(e){var r=e.getBoundingClientRect();var c=typeof e.className==='string'?e.className:'';"
    "return {t:e.tagName.toLowerCase(),id:(e.id||'').slice(0,50),c:c.slice(0,100),"
    "top:Math.round(r.top+window.scrollY),h:Math.round(r.height),w:Math.round(r.width),"
    "tag:e.cloneNode(false).outerHTML.slice(0,220)};}"
    "var all=document.querySelectorAll('*'),re=/(^|[ _-])(ad|ads|adv|advert|banner|gfa|gfp|sponsor)([ _-]|$)|adbox|naver_ad/i;"
    "for(var i=0;i<all.length;i++){var e=all[i],r=e.getBoundingClientRect(),"
    "k=(e.id||'')+' '+(typeof e.className==='string'?e.className:'');"
    "if(re.test(k)&&o.ad.length<20)o.ad.push(d(e));"
    "else if(r.width>=W*0.9&&r.height>=40&&r.height<=200&&r.top+window.scrollY<500&&o.wide.length<15)o.wide.push(d(e));}"
    "var f=document.querySelectorAll('iframe');"
    "for(var j=0;j<f.length&&j<10;j++){var x=d(f[j]);x.src=(f[j].src||'').slice(0,200);o.iframes.push(x);}"
    "(performance.getEntriesByType('resource')||[]).forEach(function(r){try{var h=new URL(r.name).host;"
    "o.hosts[h]=(o.hosts[h]||0)+1;}catch(e){}});"
    "return JSON.stringify(o);}catch(e){return 'ERR '+e;}})()";
}

static void DumpDiagnostics(void) {
    NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:
        @"GFP|Banner|Advert|NativeAd|Sponsor|Promotion|WebView|(?<![a-z])Ad[A-Z]|[a-z]Ad(View|Cell|Banner|Container|Slot|Item|Section)"
        options:0 error:nil];
    NSMutableString *out = [NSMutableString stringWithFormat:@"CafeNoAds 0.9.0 diag\n"];
    gHits = [NSMutableArray array]; gWide = [NSMutableArray array];
    gLists = [NSMutableArray array]; gWebs = [NSMutableArray array]; gLayout = [NSMutableArray array];
    CGFloat screenW = UIScreen.mainScreen.bounds.size.width;

    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            UIViewController *top = TopVC(w.rootViewController);
            if (top) [out appendFormat:@"VC: %@ (window level %.0f)\n", NSStringFromClass([top class]), w.windowLevel];
            Walk(w, [NSMutableArray array], rx, screenW);
        }
    }
    [out appendFormat:@"\n== 광고 의심 뷰 (%lu)\n%@\n", (unsigned long)gHits.count, [gHits componentsJoinedByString:@"\n"]];
    [out appendFormat:@"\n== 목록 (%lu)\n%@\n", (unsigned long)gLists.count, [gLists componentsJoinedByString:@"\n"]];
    [out appendFormat:@"\n== 높이 후킹 (%@)\n", gHookNote.length ? gHookNote : @"없음"];
    @synchronized ([CNABlockProtocol class]) {
        [out appendFormat:@"\n== 네트워크 호스트 (광고 요청 차단 %lu 건)\n%@\n", (unsigned long)gBlockedCount,
            gHostsSeen.count ? [gHostsSeen.array componentsJoinedByString:@"\n"] : @"(기록 없음)"];
    }
    [out appendFormat:@"\n== 진입 광고 뷰 레이아웃 (%lu)\n%@\n", (unsigned long)gLayout.count, [gLayout componentsJoinedByString:@"\n"]];
    [out appendFormat:@"\n== 폭 넓고 낮은 앱 자체 뷰 (%lu)\n%@\n", (unsigned long)gWide.count, [gWide componentsJoinedByString:@"\n"]];

    NSArray<WKWebView *> *webs = [gWebs copy];
    __block BOOL done = NO;
    void (^finish)(void) = ^{
        if (done) return;
        done = YES;
        UIPasteboard.generalPasteboard.string = out;
        NSLog(@"[CafeNoAds] diag copied (%lu chars)", (unsigned long)out.length);
    };
    if (webs.count == 0) { finish(); return; }

    dispatch_group_t g = dispatch_group_create();
    for (WKWebView *web in webs) {
        dispatch_group_enter(g);
        [web evaluateJavaScript:ProbeJS() completionHandler:^(id res, NSError *err) {
            [out appendFormat:@"\n== WEB %@ %.0fx%.0f\n%@\n", NSStringFromClass([web class]),
                web.bounds.size.width, web.bounds.size.height, res ?: err.localizedDescription];
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), finish);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), finish);
}

// ---- 적용 --------------------------------------------------------------

static NSMutableSet<NSString *> *gDone;

static void ApplyHooks(void) {
    @synchronized ([NSObject class]) {
        if (!gDone) gDone = [NSMutableSet set];

        for (NSString *name in AdClassNames()) {
            if ([gDone containsObject:name]) continue;
            Class cls = objc_getClass(name.UTF8String);
            if (!cls || ![cls isSubclassOfClass:[UIView class]]) continue;
            Hook(cls, @selector(setHidden:), (IMP)H_setHidden);
            Hook(cls, @selector(didMoveToSuperview), (IMP)H_didMoveToSuperview);
            Hook(cls, @selector(didMoveToWindow), (IMP)H_didMoveToWindow);

            BOOL isTableCell = [cls isSubclassOfClass:[UITableViewCell class]];
            BOOL isCollectionCell = [cls isSubclassOfClass:[UICollectionViewCell class]];
            if (isTableCell || isCollectionCell) [gAdCellClasses addObject:cls];
            if (isTableCell || isCollectionCell) {
                Hook(cls, @selector(sizeThatFits:), (IMP)H_cellSizeThatFits);
                Hook(cls, @selector(systemLayoutSizeFittingSize:withHorizontalFittingPriority:verticalFittingPriority:),
                     (IMP)H_cellSystemLayoutSize);
            }
            if (isCollectionCell) {
                Hook(cls, @selector(preferredLayoutAttributesFittingAttributes:), (IMP)H_preferredAttributes);
                Hook(cls, @selector(applyLayoutAttributes:), (IMP)H_applyLayoutAttributes);
            }
            if (!isTableCell && !isCollectionCell && ![name isEqualToString:@"_TtC9NaverCafe24InCafeGFPShareAdvertView"]) {
                Hook(cls, @selector(updateConstraints), (IMP)H_adUpdateConstraints);
            }
            if ([name isEqualToString:@"_TtC9NaverCafe24InCafeGFPShareAdvertView"]) {
                gEntryAdClass = cls;
                Hook(cls, @selector(updateConstraints), (IMP)H_entryUpdateConstraints);
                Hook([NSLayoutConstraint class], @selector(setConstant:), (IMP)H_setConstant);
            }
            [gDone addObject:name];
            NSLog(@"[CafeNoAds] hooked %@", name);
        }
    }
}

// UIKit/WebKit 클래스는 로드 즉시 후킹한다 (앱이 첫 화면을 만들기 전에 적용되어야 한다).
static void HookSystemClasses(BOOL ads, BOOL web) {
    if (web) {
        HookWebClass([WKWebView class]);
        // 앱의 WKWebView 하위 클래스가 위 메서드를 직접 구현해 부모를 거치지 않을 수 있어 함께 건다.
        for (NSString *n in @[@"CafeNetwork.WKCookieWebView", @"_TtC11CafeNetwork15WKCookieWebView"]) {
            Class c = NSClassFromString(n);
            if (c && c != [WKWebView class] && [c isSubclassOfClass:[WKWebView class]]) { HookWebClass(c); break; }
        }
    }
    if (!ads) return;
    Class cl = [UICollectionViewCompositionalLayout class];
    Hook(cl, @selector(initWithSectionProvider:), (IMP)H_initProvider);
    Hook(cl, @selector(initWithSectionProvider:configuration:), (IMP)H_initProviderConfig);
    [NSURLProtocol registerClass:[CNABlockProtocol class]];  // 공유 세션 / NSURLConnection
    Class sessionMeta = object_getClass([NSURLSession class]);
    Hook(sessionMeta, @selector(sessionWithConfiguration:), (IMP)H_sessionCfg);
    Hook(sessionMeta, @selector(sessionWithConfiguration:delegate:delegateQueue:), (IMP)H_sessionCfgDelQ);
    Hook([UITableView class], @selector(dequeueReusableCellWithIdentifier:forIndexPath:), (IMP)H_dequeue);
    Hook([UICollectionView class], @selector(dequeueReusableCellWithReuseIdentifier:forIndexPath:), (IMP)H_dequeue);
}

__attribute__((constructor)) static void CafeNoAdsInit(void) {
    gOrig = [NSMutableDictionary dictionary];
    gAdCellClasses = [NSMutableArray array];
    gHookNote = [NSMutableString string];
    CTRegister(@"ads", @"0.9.0");
    CTRegister(@"webAds", @"0.9.0");
    BOOL adsOn = CTPrefOn(@"CafeTweak.ads"), webOn = CTPrefOn(@"CafeTweak.webAds");
    HookSystemClasses(adsOn, webOn);
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    if (adsOn) {
        // 앱 클래스가 아직 등록되지 않았을 수 있어 시점을 바꿔 여러 번 시도한다 (중복 적용은 막혀 있다).
        dispatch_async(dispatch_get_main_queue(), ^{ ApplyHooks(); });
        for (NSNotificationName n in @[UIApplicationDidFinishLaunchingNotification,
                                       UIApplicationDidBecomeActiveNotification]) {
            [nc addObserverForName:n object:nil queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) { ApplyHooks(); }];
        }
    }
#if CNA_DIAG
    [nc addObserverForName:UIApplicationUserDidTakeScreenshotNotification object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) { DumpDiagnostics(); }];
#endif
}
