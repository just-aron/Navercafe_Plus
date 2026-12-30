// CafeTabBar 0.1.0 - 네이버 카페 iOS 앱 하단 탭바를 커스터마이징한다 (숨기기 및 순서 변경).
// ("카페홈" 탭(원본 인덱스 0)은 항상 첫 번째 자리에 고정되며 숨길 수 없다.)
// Substrate 없이 Objective-C 런타임만 사용한다 (사이드로딩 주입 / 탈옥 트윅 공용).
//
// NaverCafe 26.1214.0 분석 기반:
//  - _TtC9NaverCafe16TabBarController 는 고정 인덱스/열거형 기반으로 화면 이동/배지를 처리하므로
//    viewControllers 배열을 축소하거나 재정렬하면 크래시나 잘못된 탭 이동이 발생한다.
//  - 따라서 TabBarController.viewControllers 는 건드리지 않고,
//    _TtC9NaverCafe19TabBarContainerView 안의 UI만 안전하게 숨김/재정렬한다:
//      1) 커스텀 탭바(UIStackView + _TtC9NaverCafe12TabBarButton):
//         tabBarButtons 배열을 유지한 채 버튼의 hidden 속성과 stackView.arrangedSubviews 순서만 변경.
//      2) 네이티브 탭바(iOS 26 Liquid Glass, TabBarContainerView 내부의 UITabBar):
//         -[UITabBar setItems:animated:] / -[UITabBar setItems:] 에서 원본 UITabBarItem 객체를
//         그대로 필터링/재정렬하여 전달 (tabBar:didSelectItem: 매핑 유지).
//
// 설정 키 (NSUserDefaults):
//  - CafeTweak.tabBar (BOOL, 기본값 YES): 탭바 커스터마이징 활성화 여부
//  - CafeTweak.tabBar.hidden (NSArray<NSNumber *>): 숨길 원본 인덱스 목록 (0 은 항상 제외)
//  - CafeTweak.tabBar.order (NSArray<NSNumber *>): 표시 순서(원본 인덱스) (0 은 항상 맨 앞)
//  - CafeTweak.tabBar.discovered (NSArray<NSDictionary *>): 앱에서 감지한 탭 @{@"index", @"title"}
// 알림:
//  - "CafeTweak.tabBar.changed": 설정 화면에서 변경 시 즉시 반영

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString *const kLoadedDomain    = @"CafeTweakLoaded";
static NSString *const kPrefEnabled     = @"CafeTweak.tabBar";
static NSString *const kPrefHidden      = @"CafeTweak.tabBar.hidden";
static NSString *const kPrefOrder       = @"CafeTweak.tabBar.order";
static NSString *const kPrefDiscovered  = @"CafeTweak.tabBar.discovered";
static NSString *const kChangedNotif    = @"CafeTweak.tabBar.changed";

static const void *kOrigIndexKey        = &kOrigIndexKey;
static const void *kForceHiddenKey      = &kForceHiddenKey;
static const void *kOrigNativeItemsKey  = &kOrigNativeItemsKey;

static BOOL PrefOn(NSString *key) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return v ? [v boolValue] : YES;
}

static void Register(NSString *name, NSString *version) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *m = [[d volatileDomainForName:kLoadedDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    m[name] = version;
    [d setVolatileDomain:m forName:kLoadedDomain];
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

static void Hook(Class cls, SEL sel, IMP imp) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || gOrig[KeyFor(cls, sel)]) return;
    gOrig[KeyFor(cls, sel)] = [NSValue valueWithPointer:(void *)method_getImplementation(m)];
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, imp);
    }
}

// ---- 설정 정규화 -------------------------------------------------------

// 원본 인덱스 0(카페홈)은 절대 숨길 수 없다.
static NSSet<NSNumber *> *SanitizedHiddenSet(NSUInteger count) {
    NSMutableSet<NSNumber *> *set = [NSMutableSet set];
    NSArray *raw = [[NSUserDefaults standardUserDefaults] arrayForKey:kPrefHidden];
    for (id obj in raw) {
        if (![obj isKindOfClass:[NSNumber class]]) continue;
        NSInteger idx = [obj integerValue];
        if (idx >= 1 && (NSUInteger)idx < count) {
            [set addObject:@(idx)];
        }
    }
    return set;
}

// 원본 인덱스 0(카페홈)은 항상 맨 앞(순서 0)에 위치한다.
static NSArray<NSNumber *> *SanitizedOrder(NSUInteger count) {
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    if (count == 0) return order;

    [order addObject:@(0)];
    [seen addObject:@(0)];

    NSArray *raw = [[NSUserDefaults standardUserDefaults] arrayForKey:kPrefOrder];
    for (id obj in raw) {
        if (![obj isKindOfClass:[NSNumber class]]) continue;
        NSInteger idx = [obj integerValue];
        if (idx >= 1 && (NSUInteger)idx < count && ![seen containsObject:@(idx)]) {
            [order addObject:@(idx)];
            [seen addObject:@(idx)];
        }
    }
    for (NSUInteger i = 1; i < count; i++) {
        NSNumber *n = @(i);
        if (![seen containsObject:n]) {
            [order addObject:n];
            [seen addObject:n];
        }
    }
    return order;
}

static void SaveDiscoveredIfChanged(NSArray<NSDictionary *> *discovered) {
    if (discovered.count == 0) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSArray *existing = [d arrayForKey:kPrefDiscovered];
    if (existing && [existing isEqualToArray:discovered]) return;
    [d setObject:discovered forKey:kPrefDiscovered];
}

// ---- 클래스 조회 도우미 ------------------------------------------------

static Class gContainerClass;
static Class gButtonClass;
static Class gBadgeClass;

static Class ResolveClass(NSString *mangled, NSString *swiftName) {
    Class c = NSClassFromString(mangled);
    if (!c && swiftName) c = NSClassFromString(swiftName);
    return c;
}

static BOOL IsTabBarContainer(id obj) {
    if (!obj) return NO;
    if (gContainerClass && [obj isKindOfClass:gContainerClass]) return YES;
    return [NSStringFromClass([obj class]) containsString:@"TabBarContainerView"];
}

static BOOL IsTabBarButton(id obj) {
    if (!obj) return NO;
    if (gButtonClass && [obj isKindOfClass:gButtonClass]) return YES;
    return [NSStringFromClass([obj class]) containsString:@"TabBarButton"];
}

static BOOL IsInsideBadgeView(UIView *v, UIView *stopAt) {
    for (UIView *cur = v; cur && cur != stopAt; cur = cur.superview) {
        if (gBadgeClass && [cur isKindOfClass:gBadgeClass]) return YES;
        if ([NSStringFromClass([cur class]) containsString:@"TabBarBadgeView"]) return YES;
    }
    return NO;
}

static UILabel *FindTitleLabel(UIView *root, UIView *stopAt) {
    for (UIView *sub in root.subviews) {
        if (IsInsideBadgeView(sub, stopAt)) continue;
        if ([sub isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)sub;
            if (lbl.text.length > 0) return lbl;
        }
        UILabel *found = FindTitleLabel(sub, stopAt);
        if (found) return found;
    }
    return nil;
}

static NSString *TitleForButton(UIView *btn, NSUInteger idx) {
    UILabel *lbl = FindTitleLabel(btn, btn);
    if (lbl.text.length > 0) return lbl.text;
    if (btn.accessibilityLabel.length > 0) return btn.accessibilityLabel;
    if (idx == 0) return @"카페홈";
    return [NSString stringWithFormat:@"탭 %lu", (unsigned long)idx];
}

static NSString *TitleForNativeItem(UITabBarItem *item, NSUInteger idx) {
    if (item.title.length > 0) return item.title;
    if (item.accessibilityLabel.length > 0) return item.accessibilityLabel;
    if (idx == 0) return @"카페홈";
    return [NSString stringWithFormat:@"탭 %lu", (unsigned long)idx];
}

// ---- 커스텀 탭바 (UIStackView + TabBarButton) --------------------------

static NSHashTable<UIView *> *gContainers;
static BOOL gApplyingCustom = NO;

static UIStackView *FindButtonStackView(UIView *root) {
    if ([root isKindOfClass:[UIStackView class]]) {
        UIStackView *sv = (UIStackView *)root;
        NSUInteger btnCount = 0;
        for (UIView *a in sv.arrangedSubviews) {
            if (IsTabBarButton(a)) btnCount++;
        }
        if (btnCount >= 1) return sv;
    }
    for (UIView *sub in root.subviews) {
        UIStackView *found = FindButtonStackView(sub);
        if (found) return found;
    }
    return nil;
}

static void TrackContainer(UIView *container) {
    if (!container) return;
    if (!gContainers) gContainers = [NSHashTable weakObjectsHashTable];
    [gContainers addObject:container];
}

static void ApplyCustomStack(UIView *container) {
    if (gApplyingCustom || !container) return;
    UIStackView *stack = FindButtonStackView(container);
    if (!stack) return;

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *v in stack.arrangedSubviews) {
        if (IsTabBarButton(v)) [buttons addObject:v];
    }
    if (buttons.count == 0) return;

    gApplyingCustom = YES;
    @try {
        // 각 버튼에 원본 인덱스 부여 (처음 발견한 순서 유지)
        BOOL anyTagged = NO;
        NSMutableSet<NSNumber *> *used = [NSMutableSet set];
        for (UIView *b in buttons) {
            NSNumber *n = objc_getAssociatedObject(b, kOrigIndexKey);
            if (n) {
                anyTagged = YES;
                [used addObject:n];
            }
        }
        if (!anyTagged) {
            for (NSUInteger i = 0; i < buttons.count; i++) {
                objc_setAssociatedObject(buttons[i], kOrigIndexKey, @(i), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [used addObject:@(i)];
            }
        } else {
            NSUInteger nextIdx = 0;
            for (UIView *b in buttons) {
                if (!objc_getAssociatedObject(b, kOrigIndexKey)) {
                    while ([used containsObject:@(nextIdx)]) nextIdx++;
                    objc_setAssociatedObject(b, kOrigIndexKey, @(nextIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [used addObject:@(nextIdx)];
                }
            }
        }

        // 원본 인덱스 기준 정렬 및 맵 구성
        NSMutableDictionary<NSNumber *, UIView *> *byIndex = [NSMutableDictionary dictionary];
        NSUInteger maxIdx = 0;
        for (UIView *b in buttons) {
            NSNumber *n = objc_getAssociatedObject(b, kOrigIndexKey);
            byIndex[n] = b;
            if (n.unsignedIntegerValue > maxIdx) maxIdx = n.unsignedIntegerValue;
        }
        NSUInteger count = maxIdx + 1;

        NSMutableArray<NSDictionary *> *discovered = [NSMutableArray array];
        for (NSUInteger i = 0; i < count; i++) {
            UIView *b = byIndex[@(i)];
            if (!b) continue;
            [discovered addObject:@{@"index": @(i), @"title": TitleForButton(b, i)}];
        }
        SaveDiscoveredIfChanged(discovered);

        BOOL enabled = PrefOn(kPrefEnabled);
        NSSet<NSNumber *> *hiddenSet = enabled ? SanitizedHiddenSet(count) : [NSSet set];
        NSArray<NSNumber *> *order = enabled ? SanitizedOrder(count) : nil;

        NSMutableArray<UIView *> *desired = [NSMutableArray array];
        if (enabled) {
            for (NSNumber *n in order) {
                UIView *b = byIndex[n];
                if (b) [desired addObject:b];
            }
        } else {
            for (NSUInteger i = 0; i < count; i++) {
                UIView *b = byIndex[@(i)];
                if (b) [desired addObject:b];
            }
        }

        // 숨김 상태 적용 (인덱스 0 은 항상 표시)
        for (UIView *b in desired) {
            NSNumber *n = objc_getAssociatedObject(b, kOrigIndexKey);
            BOOL shouldHide = (n.integerValue != 0) && [hiddenSet containsObject:n];
            objc_setAssociatedObject(b, kForceHiddenKey, shouldHide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (b.hidden != shouldHide) {
                b.hidden = shouldHide;
            }
        }

        // 순서가 다른 경우에만 arrangedSubviews 재정렬 (tabBarButtons 원본 배열은 유지)
        NSArray<UIView *> *current = stack.arrangedSubviews;
        BOOL sameOrder = (current.count == desired.count);
        if (sameOrder) {
            for (NSUInteger i = 0; i < desired.count; i++) {
                if (current[i] != desired[i]) {
                    sameOrder = NO;
                    break;
                }
            }
        }
        if (!sameOrder && desired.count == current.count) {
            for (UIView *b in desired) {
                [stack removeArrangedSubview:b];
            }
            for (UIView *b in desired) {
                [stack addArrangedSubview:b];
            }
            [stack setNeedsLayout];
        }
    } @catch (NSException *e) {
        NSLog(@"[CafeTabBar] ApplyCustomStack error: %@", e);
    }
    gApplyingCustom = NO;
}

// ---- 네이티브 탭바 (iOS 26 Liquid Glass UITabBar) ----------------------

static BOOL gApplyingNative = NO;

static BOOL IsContainerNativeTabBar(UITabBar *bar) {
    if (!bar) return NO;
    // UITabBarController 가 직접 관리하는 탭바는 건드리지 않는다.
    if (bar.delegate && [bar.delegate isKindOfClass:[UITabBarController class]]) return NO;
    if (bar.delegate && IsTabBarContainer(bar.delegate)) return YES;
    UIView *cur = bar.superview;
    for (int i = 0; cur && i < 5; i++, cur = cur.superview) {
        if (IsTabBarContainer(cur)) return YES;
    }
    return NO;
}

static UITabBar *FindNativeTabBar(UIView *root) {
    if ([root isKindOfClass:[UITabBar class]]) {
        UITabBar *bar = (UITabBar *)root;
        if (IsContainerNativeTabBar(bar)) return bar;
    }
    for (UIView *sub in root.subviews) {
        UITabBar *found = FindNativeTabBar(sub);
        if (found) return found;
    }
    return nil;
}

static NSArray<UITabBarItem *> *BuildNativeItems(NSArray<UITabBarItem *> *origItems) {
    NSUInteger count = origItems.count;
    if (count == 0) return origItems;

    NSMutableArray<NSDictionary *> *discovered = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        [discovered addObject:@{@"index": @(i), @"title": TitleForNativeItem(origItems[i], i)}];
    }
    SaveDiscoveredIfChanged(discovered);

    if (!PrefOn(kPrefEnabled)) return origItems;

    NSSet<NSNumber *> *hiddenSet = SanitizedHiddenSet(count);
    NSArray<NSNumber *> *order = SanitizedOrder(count);

    NSMutableArray<UITabBarItem *> *result = [NSMutableArray array];
    for (NSNumber *n in order) {
        NSUInteger idx = n.unsignedIntegerValue;
        if (idx >= count) continue;
        if (idx != 0 && [hiddenSet containsObject:n]) continue;
        [result addObject:origItems[idx]];
    }
    if (result.count == 0) {
        [result addObject:origItems[0]];
    }
    return result;
}

static void ApplyNativeTabBar(UITabBar *bar, BOOL animated) {
    if (gApplyingNative || !bar || !IsContainerNativeTabBar(bar)) return;
    NSArray<UITabBarItem *> *origItems = objc_getAssociatedObject(bar, kOrigNativeItemsKey);
    if (!origItems) {
        if (bar.items.count == 0) return;
        origItems = [bar.items copy];
        objc_setAssociatedObject(bar, kOrigNativeItemsKey, origItems, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (origItems.count == 0) return;

    NSArray<UITabBarItem *> *target = BuildNativeItems(origItems);
    BOOL same = (bar.items.count == target.count);
    if (same) {
        for (NSUInteger i = 0; i < target.count; i++) {
            if (bar.items[i] != target[i]) {
                same = NO;
                break;
            }
        }
    }
    if (same) return;

    gApplyingNative = YES;
    @try {
        [bar setItems:target animated:animated];
    } @catch (NSException *e) {
        NSLog(@"[CafeTabBar] ApplyNativeTabBar error: %@", e);
    }
    gApplyingNative = NO;
}

static void ApplyToContainer(UIView *container) {
    if (!container) return;
    ApplyCustomStack(container);
    UITabBar *bar = FindNativeTabBar(container);
    if (bar) ApplyNativeTabBar(bar, NO);
}

static void ApplyToAllContainers(void) {
    if (!gContainers) return;
    for (UIView *container in gContainers.allObjects) {
        ApplyToContainer(container);
    }
}

// ---- 후킹 구현 ---------------------------------------------------------

static void H_btnSetHidden(id self, SEL _cmd, BOOL hidden) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return;
    if (objc_getAssociatedObject(self, kForceHiddenKey)) {
        ((void (*)(id, SEL, BOOL))orig)(self, _cmd, YES);
        return;
    }
    ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void H_containerDidMoveToWindow(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    UIView *container = (UIView *)self;
    if (container.window) {
        TrackContainer(container);
        ApplyToContainer(container);
    }
}

static void H_containerLayoutSubviews(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    UIView *container = (UIView *)self;
    TrackContainer(container);
    ApplyCustomStack(container);
}

static void H_tabBarSetItemsAnimated(id self, SEL _cmd, NSArray<UITabBarItem *> *items, BOOL animated) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return;
    UITabBar *bar = (UITabBar *)self;
    if (gApplyingNative || !IsContainerNativeTabBar(bar) || items.count == 0) {
        ((void (*)(id, SEL, id, BOOL))orig)(self, _cmd, items, animated);
        return;
    }
    objc_setAssociatedObject(bar, kOrigNativeItemsKey, [items copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray<UITabBarItem *> *filtered = BuildNativeItems(items);
    gApplyingNative = YES;
    @try {
        ((void (*)(id, SEL, id, BOOL))orig)(self, _cmd, filtered, animated);
    } @catch (NSException *e) {
        ((void (*)(id, SEL, id, BOOL))orig)(self, _cmd, items, animated);
    }
    gApplyingNative = NO;
}

static void H_tabBarSetItems(id self, SEL _cmd, NSArray<UITabBarItem *> *items) {
    IMP orig = OrigFor(self, _cmd);
    if (!orig) return;
    UITabBar *bar = (UITabBar *)self;
    if (gApplyingNative || !IsContainerNativeTabBar(bar) || items.count == 0) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, items);
        return;
    }
    objc_setAssociatedObject(bar, kOrigNativeItemsKey, [items copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray<UITabBarItem *> *filtered = BuildNativeItems(items);
    gApplyingNative = YES;
    @try {
        ((void (*)(id, SEL, id))orig)(self, _cmd, filtered);
    } @catch (NSException *e) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, items);
    }
    gApplyingNative = NO;
}

// ---- 적용 --------------------------------------------------------------

static void ApplyHooks(void) {
    if (!gContainerClass) gContainerClass = ResolveClass(@"_TtC9NaverCafe19TabBarContainerView", @"NaverCafe.TabBarContainerView");
    if (!gButtonClass)    gButtonClass    = ResolveClass(@"_TtC9NaverCafe12TabBarButton", @"NaverCafe.TabBarButton");
    if (!gBadgeClass)     gBadgeClass     = ResolveClass(@"_TtC9NaverCafe15TabBarBadgeView", @"NaverCafe.TabBarBadgeView");

    if (gContainerClass) {
        Hook(gContainerClass, @selector(didMoveToWindow), (IMP)H_containerDidMoveToWindow);
        Hook(gContainerClass, @selector(layoutSubviews), (IMP)H_containerLayoutSubviews);
    }
    if (gButtonClass) {
        Hook(gButtonClass, @selector(setHidden:), (IMP)H_btnSetHidden);
    }
}

__attribute__((constructor)) static void CafeTabBarInit(void) {
    gOrig = [NSMutableDictionary dictionary];
    gContainers = [NSHashTable weakObjectsHashTable];
    Register(@"tabBar", @"0.1.0");

    // 시스템 UITabBar 훅은 즉시 설치 (TabBarContainerView 내부의 네이티브 탭바에만 반응)
    Hook([UITabBar class], @selector(setItems:animated:), (IMP)H_tabBarSetItemsAnimated);
    Hook([UITabBar class], @selector(setItems:), (IMP)H_tabBarSetItems);

    ApplyHooks();
    dispatch_async(dispatch_get_main_queue(), ^{ ApplyHooks(); });

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSNotificationName n in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification]) {
        [nc addObserverForName:n object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) { ApplyHooks(); }];
    }
    [nc addObserverForName:kChangedNotif object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    ApplyToAllContainers();
                }];
}
