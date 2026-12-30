// CafeTweakSettings 0.2.0 - 네이버 카페 앱 메인 탭바의 "카페홈" 탭을 길게 누르면 트윅 설정 화면을 띄운다.
// (CafeNoAds / CafeLinkExternal / CafeTabBar 와 별개의 독립 트윅. Substrate 없이 Objective-C 런타임만 사용한다.)
//
// - 길게 누르기는 NaverCafe.TabBarContainerView(일반 UIView) 에 붙인다.
//   (CustomTabBar 는 addGestureRecognizer: 를 직접 재정의하고 있어 피한다.)
// - 첫 번째 탭의 영역만 반응한다. 영역은 TabBarButton 이 보이면 그 위치로, 아니면 UITabBar 의 항목 수로 나눠 계산한다.
// - 설정 값은 NSUserDefaults 의 "CafeTweak.*" 키에 저장하고, 각 트윅이 앱 시작 시 읽는다.
//   탭바 구성(숨김/순서)은 변경 즉시 "CafeTweak.tabBar.changed" 알림을 보내 실시간 반영된다.
// - 각 트윅은 시작할 때 휘발성 도메인 "CafeTweakLoaded" 에 자기 버전을 기록해, 이 화면이 설치 여부를 보여 준다.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kLoadedDomain      = @"CafeTweakLoaded";
static NSString *const kTabHiddenKey      = @"CafeTweak.tabBar.hidden";
static NSString *const kTabOrderKey       = @"CafeTweak.tabBar.order";
static NSString *const kTabDiscoveredKey  = @"CafeTweak.tabBar.discovered";
static NSString *const kTabChangedNotif   = @"CafeTweak.tabBar.changed";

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

// ---- 내비게이션 컨트롤러 (다크모드 지원) --------------------------------
// 네이버 카페는 viewDidLoad 를 swizzle 해서 isEnabledDarkModeUsable 이 NO 인 VC 를 라이트 모드로 강제한다.

@interface CTNavigationController : UINavigationController
@property (nonatomic, assign) UIUserInterfaceStyle cafeStyle;
@end

@implementation CTNavigationController

- (BOOL)isEnabledDarkModeUsable {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (self.cafeStyle != UIUserInterfaceStyleUnspecified) {
        self.overrideUserInterfaceStyle = self.cafeStyle;
    }
    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithDefaultBackground];
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.labelColor};
    self.navigationBar.standardAppearance = appearance;
    self.navigationBar.scrollEdgeAppearance = appearance;
    self.navigationBar.compactAppearance = appearance;
}

@end

// ---- 탭바 편집 화면 ----------------------------------------------------

@interface CTTabBarEditorViewController : UITableViewController
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *hiddenSet;
@end

@implementation CTTabBarEditorViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (BOOL)isEnabledDarkModeUsable {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self.navigationController isKindOfClass:[CTNavigationController class]]) {
        UIUserInterfaceStyle style = ((CTNavigationController *)self.navigationController).cafeStyle;
        if (style != UIUserInterfaceStyleUnspecified) {
            self.overrideUserInterfaceStyle = style;
        }
    }
    self.title = @"탭바 구성 편집";
    self.tableView.editing = YES;
    self.tableView.allowsSelectionDuringEditing = YES;
    [self loadTabState];
}

- (void)loadTabState {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSArray<NSDictionary *> *discovered = [d arrayForKey:kTabDiscoveredKey];
    NSMutableDictionary<NSNumber *, NSString *> *titleMap = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber *> *allIndices = [NSMutableArray array];

    for (id obj in discovered) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSNumber *idx = obj[@"index"];
        NSString *title = obj[@"title"];
        if (![idx isKindOfClass:[NSNumber class]]) continue;
        if (!titleMap[idx]) {
            titleMap[idx] = ([title isKindOfClass:[NSString class]] && title.length > 0)
                ? title
                : (idx.integerValue == 0 ? @"카페홈" : [NSString stringWithFormat:@"탭 %ld", (long)idx.integerValue]);
            [allIndices addObject:idx];
        }
    }
    [allIndices sortUsingSelector:@selector(compare:)];

    // 숨김 목록 (0 은 항상 제외)
    self.hiddenSet = [NSMutableSet set];
    for (id obj in [d arrayForKey:kTabHiddenKey]) {
        if ([obj isKindOfClass:[NSNumber class]] && [obj integerValue] >= 1) {
            [self.hiddenSet addObject:obj];
        }
    }

    // 순서 목록 (0 은 항상 맨 앞)
    NSMutableArray<NSNumber *> *ordered = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    if (titleMap[@(0)]) {
        [ordered addObject:@(0)];
        [seen addObject:@(0)];
    }
    for (id obj in [d arrayForKey:kTabOrderKey]) {
        if (![obj isKindOfClass:[NSNumber class]]) continue;
        if (titleMap[obj] && ![seen containsObject:obj]) {
            [ordered addObject:obj];
            [seen addObject:obj];
        }
    }
    for (NSNumber *idx in allIndices) {
        if (![seen containsObject:idx]) {
            [ordered addObject:idx];
            [seen addObject:idx];
        }
    }

    self.items = [NSMutableArray array];
    for (NSNumber *idx in ordered) {
        [self.items addObject:@{@"index": idx, @"title": titleMap[idx]}];
    }
}

- (void)saveAndNotify {
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    NSMutableArray<NSNumber *> *hidden = [NSMutableArray array];
    for (NSDictionary *item in self.items) {
        NSNumber *idx = item[@"index"];
        [order addObject:idx];
        if (idx.integerValue != 0 && [self.hiddenSet containsObject:idx]) {
            [hidden addObject:idx];
        }
    }
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:order forKey:kTabOrderKey];
    [d setObject:hidden forKey:kTabHiddenKey];
    [d synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTabChangedNotif object:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return (NSInteger)self.items.count;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"탭 목록" : nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s != 0) return nil;
    if (self.items.count == 0) {
        return @"감지된 탭이 없습니다. 메인 화면으로 한 번 돌아간 뒤 다시 열어주세요.";
    }
    return @"카페홈은 항상 첫 번째 자리에 고정되며 숨길 수 없어요. 오른쪽 손잡이를 끌어 순서를 바꾸고 스위치로 표시 여부를 설정하세요. 변경 사항은 즉시 반영돼요.";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.section == 1) {
        cell.textLabel.text = @"기본값으로 초기화";
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.showsReorderControl = NO;
        return cell;
    }

    NSDictionary *item = self.items[ip.row];
    NSNumber *origIdx = item[@"index"];
    BOOL isHome = (origIdx.integerValue == 0);

    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = item[@"title"];
    cell.showsReorderControl = !isHome;

    if (isHome) {
        UILabel *badge = [[UILabel alloc] init];
        badge.text = @"고정";
        badge.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        badge.textColor = UIColor.secondaryLabelColor;
        badge.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:badge];
        [NSLayoutConstraint activateConstraints:@[
            [badge.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [badge.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        ]];
    } else {
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = ![self.hiddenSet containsObject:origIdx];
        sw.tag = origIdx.integerValue;
        sw.translatesAutoresizingMaskIntoConstraints = NO;
        [sw addTarget:self action:@selector(tabSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        [cell.contentView addSubview:sw];
        [NSLayoutConstraint activateConstraints:@[
            [sw.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-12],
            [sw.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        ]];
    }
    return cell;
}

- (void)tabSwitchChanged:(UISwitch *)sw {
    NSNumber *origIdx = @(sw.tag);
    if (origIdx.integerValue == 0) return;
    if (sw.on) {
        [self.hiddenSet removeObject:origIdx];
    } else {
        [self.hiddenSet addObject:origIdx];
    }
    [self saveAndNotify];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {
    return NO;
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0) return NO;
    return [self.items[ip.row][@"index"] integerValue] != 0;
}

- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0) return NO;
    return [self.items[ip.row][@"index"] integerValue] != 0;
}

- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)src
                                                       toProposedIndexPath:(NSIndexPath *)dst {
    if (dst.section != 0) {
        return [NSIndexPath indexPathForRow:(NSInteger)self.items.count - 1 inSection:0];
    }
    // 0번(카페홈) 위로 이동할 수 없도록 제한
    if (dst.row == 0 && self.items.count > 1) {
        return [NSIndexPath indexPathForRow:1 inSection:0];
    }
    return dst;
}

- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (from.section != 0 || to.section != 0 || from.row == to.row) return;
    NSDictionary *moved = self.items[from.row];
    [self.items removeObjectAtIndex:from.row];
    [self.items insertObject:moved atIndex:to.row];
    [self saveAndNotify];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:kTabHiddenKey];
    [d removeObjectForKey:kTabOrderKey];
    [d synchronize];
    [self loadTabState];
    [self.tableView reloadData];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTabChangedNotif object:nil];
}

@end

// ---- 설정 화면 ---------------------------------------------------------

static NSArray<NSDictionary *> *Rows(void) {
    return @[
        @{@"key": @"CafeTweak.ads",    @"mod": @"ads",    @"title": @"광고 제거",
          @"detail": @"배너, 목록 사이 광고, 빈 공간, 카페홈 프로모션 배너, 글 화면·댓글 광고"},
        @{@"key": @"CafeTweak.link",   @"mod": @"link",   @"title": @"외부 링크를 기본 브라우저로",
          @"detail": @"앱 안 웹 화면 대신 기본 브라우저로 열기 (네이버 주소 제외)"},
        @{@"key": @"CafeTweak.tabBar", @"mod": @"tabBar", @"title": @"탭바 커스터마이징",
          @"detail": @"하단 탭 숨기기 및 순서 변경 (카페홈 고정)"},
    ];
}

@interface CTSettingsViewController : UITableViewController
@end

@implementation CTSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (BOOL)isEnabledDarkModeUsable {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self.navigationController isKindOfClass:[CTNavigationController class]]) {
        UIUserInterfaceStyle style = ((CTNavigationController *)self.navigationController).cafeStyle;
        if (style != UIUserInterfaceStyleUnspecified) {
            self.overrideUserInterfaceStyle = style;
        }
    }
    self.title = @"Navercafe Plus";
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
}

- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? (NSInteger)Rows().count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return @"기능";
    if (s == 1) return @"탭바";
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"스위치를 바꾼 뒤에는 앱을 완전히 종료하고 다시 열어야 적용돼요." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 1) {
        NSString *ver = [[NSUserDefaults standardUserDefaults] volatileDomainForName:kLoadedDomain][@"tabBar"];
        cell.textLabel.text = @"탭바 구성 편집";
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        if (ver) {
            cell.detailTextLabel.text = @"카페홈은 고정, 나머지 탭 숨기기 및 순서 변경";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.textColor = UIColor.secondaryLabelColor;
            cell.detailTextLabel.text = @"CafeTabBar 가 설치되지 않음";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        return cell;
    }
    if (ip.section == 2) {
        cell.textLabel.text = @"앱 종료";
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.detailTextLabel.text = @"종료한 뒤 앱을 직접 다시 열어주세요.";
        return cell;
    }
    NSDictionary *r = Rows()[ip.row];
    NSString *ver = [[NSUserDefaults standardUserDefaults] volatileDomainForName:kLoadedDomain][r[@"mod"]];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = r[@"title"];
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.text = ver ? [NSString stringWithFormat:@"%@\n설치됨 %@", r[@"detail"], ver]
                                    : [NSString stringWithFormat:@"%@\n설치되지 않음", r[@"detail"]];
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = PrefOn(r[@"key"]);
    sw.enabled = ver != nil;
    sw.tag = ip.row;
    [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)toggled:(UISwitch *)sw {
    NSDictionary *r = Rows()[sw.tag];
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:r[@"key"]];
    if ([r[@"mod"] isEqualToString:@"tabBar"]) {
        [[NSUserDefaults standardUserDefaults] synchronize];
        [[NSNotificationCenter defaultCenter] postNotificationName:kTabChangedNotif object:nil];
    }
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) {
        NSString *ver = [[NSUserDefaults standardUserDefaults] volatileDomainForName:kLoadedDomain][@"tabBar"];
        if (!ver) return;
        [self.navigationController pushViewController:[[CTTabBarEditorViewController alloc] init] animated:YES];
        return;
    }
    if (ip.section != 2) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"앱을 종료할까요?"
                                                               message:@"종료한 뒤 앱을 직접 다시 열면 설정이 적용돼요."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    if (self.navigationController) {
        a.overrideUserInterfaceStyle = self.navigationController.overrideUserInterfaceStyle;
    }
    [a addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"종료" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[NSUserDefaults standardUserDefaults] synchronize];
        exit(0);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

// ---- 길게 누르기 -------------------------------------------------------

static __weak UIViewController *gShowing;

static UIViewController *TopViewController(void) {
    UIWindow *key = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]] || sc.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) key = w;
    }
    UIViewController *vc = key.rootViewController;
    for (int i = 0; vc.presentedViewController && i < 20; i++) vc = vc.presentedViewController;
    return vc;
}

static UIUserInterfaceStyle CurrentCafeInterfaceStyle(UIView *container, UIViewController *top) {
    @try {
        NSArray<NSString *> *dmNames = @[@"DarkMode", @"CafeUI.DarkMode", @"_TtC6CafeUI8DarkMode"];
        NSArray<NSString *> *boolSels = @[@"isDarkMode", @"isDarkModeEnabled", @"isEnabledDarkMode"];
        for (NSString *clsName in dmNames) {
            Class dmClass = NSClassFromString(clsName);
            if (!dmClass) continue;
            for (NSString *selName in boolSels) {
                SEL sel = NSSelectorFromString(selName);
                if ([dmClass respondsToSelector:sel]) {
                    BOOL isDark = ((BOOL (*)(id, SEL))objc_msgSend)(dmClass, sel);
                    return isDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                }
            }
            for (NSString *instSelName in @[@"shared", @"sharedInstance", @"defaultManager"]) {
                SEL instSel = NSSelectorFromString(instSelName);
                if ([dmClass respondsToSelector:instSel]) {
                    id inst = ((id (*)(id, SEL))objc_msgSend)(dmClass, instSel);
                    if (!inst) continue;
                    for (NSString *selName in boolSels) {
                        SEL sel = NSSelectorFromString(selName);
                        if ([inst respondsToSelector:sel]) {
                            BOOL isDark = ((BOOL (*)(id, SEL))objc_msgSend)(inst, sel);
                            return isDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                        }
                    }
                }
            }
        }
    } @catch (NSException *e) {}

    if (container && container.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return container.traitCollection.userInterfaceStyle;
    }
    if (top && top.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return top.traitCollection.userInterfaceStyle;
    }
    UIWindow *win = container.window ?: top.view.window;
    if (win.rootViewController && win.rootViewController.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return win.rootViewController.traitCollection.userInterfaceStyle;
    }
    if (win && win.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return win.overrideUserInterfaceStyle;
    }
    return UIUserInterfaceStyleUnspecified;
}

static void ShowSettings(UIView *container) {
    if (gShowing) return;
    UIViewController *top = TopViewController();
    if (!top) return;
    UIUserInterfaceStyle style = CurrentCafeInterfaceStyle(container, top);
    CTNavigationController *nav = [[CTNavigationController alloc] initWithRootViewController:[[CTSettingsViewController alloc] init]];
    nav.cafeStyle = style;
    nav.overrideUserInterfaceStyle = style;
    gShowing = nav;
    [top presentViewController:nav animated:YES completion:nil];
}

static void FindByName(UIView *v, NSString *needle, NSMutableArray<UIView *> *out) {
    if ([NSStringFromClass([v class]) containsString:needle]) [out addObject:v];
    for (UIView *s in v.subviews) FindByName(s, needle, out);
}

static BOOL IsVisible(UIView *v) {
    return v.window && !v.hidden && v.alpha > 0.01 && v.bounds.size.width > 1 && v.bounds.size.height > 1;
}

// container 좌표계의 점 p 가 첫 번째(카페홈) 탭 영역인지 판단한다.
static BOOL PointIsHomeTab(UIView *container, CGPoint p) {
    // 1) 앱 자체 탭 버튼(TabBarButton)이 보이면 그중 가장 왼쪽 버튼.
    NSMutableArray<UIView *> *btns = [NSMutableArray array];
    FindByName(container, @"TabBarButton", btns);
    NSMutableArray<UIView *> *vis = [NSMutableArray array];
    for (UIView *b in btns) if ([b isKindOfClass:[UIControl class]] && IsVisible(b)) [vis addObject:b];
    if (vis.count >= 1) {
        UIView *first = vis.firstObject;
        for (UIView *b in vis) {
            if ([container convertPoint:b.bounds.origin fromView:b].x < [container convertPoint:first.bounds.origin fromView:first].x) first = b;
        }
        return CGRectContainsPoint([container convertRect:first.bounds fromView:first], p);
    }
    // 2) 시스템 탭바: 항목이 놓인 영역(iOS 26 은 플래터)을 항목 수로 나눈 첫 칸.
    NSMutableArray<UIView *> *bars = [NSMutableArray array];
    FindByName(container, @"UITabBar", bars);
    UITabBar *bar = nil;
    for (UIView *b in bars) if ([b isKindOfClass:[UITabBar class]] && IsVisible(b)) { bar = (UITabBar *)b; break; }
    if (!bar) return NO;
    NSUInteger n = bar.items.count ?: 6;
    CGRect area = [container convertRect:bar.bounds fromView:bar];
    NSMutableArray<UIView *> *platters = [NSMutableArray array];
    FindByName(bar, @"TabBarItemPlatterView", platters);
    for (UIView *pl in platters) {
        if (IsVisible(pl)) { area = [container convertRect:pl.bounds fromView:pl]; break; }
    }
    CGRect first = CGRectMake(area.origin.x, area.origin.y, area.size.width / n, area.size.height);
    return CGRectContainsPoint(first, p);
}

@interface CTLongPressTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation CTLongPressTarget
- (void)fired:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIView *container = g.view;
    if (!PointIsHomeTab(container, [g locationInView:container])) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    ShowSettings(container);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;
}
@end

static const void *kInstalledKey = &kInstalledKey;
static CTLongPressTarget *gTarget;

static void InstallLongPress(UIView *container) {
    if (objc_getAssociatedObject(container, kInstalledKey)) return;
    if (!gTarget) gTarget = [CTLongPressTarget new];
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:gTarget action:@selector(fired:)];
    g.minimumPressDuration = 0.7;
    g.delegate = gTarget;
    // 인식되면(0.7초 후) 탭 버튼이 눌린 것으로 처리되지 않도록 터치를 취소한다 (기본값 YES).
    [container addGestureRecognizer:g];
    objc_setAssociatedObject(container, kInstalledKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void H_didMoveToWindow(id self, SEL _cmd) {
    IMP orig = OrigFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (((UIView *)self).window) InstallLongPress(self);
}

static void ApplyHooks(void) {
    Class c = NSClassFromString(@"_TtC9NaverCafe19TabBarContainerView");
    if (!c) c = NSClassFromString(@"NaverCafe.TabBarContainerView");
    if (c) Hook(c, @selector(didMoveToWindow), (IMP)H_didMoveToWindow);
}

__attribute__((constructor)) static void CafeTweakSettingsInit(void) {
    gOrig = [NSMutableDictionary dictionary];
    Register(@"settings", @"0.2.0");
    ApplyHooks();
    // 앱 클래스가 아직 등록되지 않았을 수 있어 시점을 바꿔 다시 시도한다 (중복 적용은 막혀 있다).
    dispatch_async(dispatch_get_main_queue(), ^{ ApplyHooks(); });
    for (NSNotificationName n in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) { ApplyHooks(); }];
    }
}
