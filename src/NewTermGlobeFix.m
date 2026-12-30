// NewTermGlobeFix.m  (3.0.6 — 地球键 + 键盘工具栏贴宽 + 终端正文整格对齐居中留白)
//
// 一、地球键：NewTerm.TextInputBase.keyboardType 默认值写死为 asciiCapable，
//    系统因此隐藏左下角地球键。二进制常量已改为 .default（patch_keyboard_globe.py），
//    这里在运行时把 UITextField / UITextView / TextInputBase 的 keyboardType 钉成 .default；
//    secure 输入框（密码框）保留系统原实现，不破坏 AutoFill。
//
// 二、工具栏宽度：不猜目标宽度，直接量。键盘真实矩形由系统通过
//    UIKeyboardFrameEndUserInfoKey 给出（屏幕坐标），换算到工具栏父视图坐标系，
//    把工具栏严丝合缝摆进这块矩形；SwiftUI 内容若比目标宽，则关掉容器裁剪、
//    摊开 hosting bounds、整体等比缩到 (目标宽 - 6) 并居中；
//    SwiftTerm.TerminalAccessory 那排按钮按总宽等比压缩。
//    拿不到键盘矩形时退回「取父容器 / 屏幕 / layout guide / 兄弟键盘宽度最小值」。
//
// 三、终端正文两侧遮挡：正文视图（TerminalTextView，UITextView）列数由
//    updateScreenSize 按 textView.frame.width / 字形宽算出。视图宽度一旦大于
//    窗口可视宽度，就会多算列、整行排到屏幕外，右端被屏幕边缘裁掉，左端又贴死。
//    这里在布局阶段把正文视图收进可视宽度并左右各留 3pt，列数随之重算。
//
// 编译：
//   clang -target arm64-apple-ios15.0 -isysroot <iPhoneOS.sdk> -dynamiclib -fobjc-arc -O2 \
//         -install_name @executable_path/NewTermGlobeFix.dylib \
//         -framework UIKit -framework Foundation -framework CoreGraphics \
//         -framework QuartzCore -o NewTermGlobeFix.dylib NewTermGlobeFix.m

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreText/CoreText.h>
#import <math.h>

#pragma mark - 一、keyboardType（地球键）

static UIKeyboardType (*origFieldGet)(id, SEL);
static void (*origFieldSet)(id, SEL, UIKeyboardType);
static UIKeyboardType (*origViewGet)(id, SEL);
static void (*origViewSet)(id, SEL, UIKeyboardType);
static UIKeyboardType (*origNTGet)(id, SEL);

static BOOL isSecure(id self) {
    if ([self respondsToSelector:@selector(isSecureTextEntry)]) return [(id)self isSecureTextEntry];
    return NO;
}
static UIKeyboardType fixFieldGet(id self, SEL _cmd) {
    if (isSecure(self) && origFieldGet) return origFieldGet(self, _cmd);
    return UIKeyboardTypeDefault;
}
static void fixFieldSet(id self, SEL _cmd, UIKeyboardType t) {
    if (origFieldSet) origFieldSet(self, _cmd, isSecure(self) ? t : UIKeyboardTypeDefault);
}
static UIKeyboardType fixViewGet(id self, SEL _cmd) {
    if (isSecure(self) && origViewGet) return origViewGet(self, _cmd);
    return UIKeyboardTypeDefault;
}
static void fixViewSet(id self, SEL _cmd, UIKeyboardType t) {
    if (origViewSet) origViewSet(self, _cmd, isSecure(self) ? t : UIKeyboardTypeDefault);
}
static UIKeyboardType fixNTGet(id self, SEL _cmd) { return UIKeyboardTypeDefault; }

#pragma mark - 二、键盘真实矩形

#define MIN_OK 150.0

static CGRect sKBScreen;        // 屏幕坐标
static BOOL   sHasKB;
static CGFloat sKBWidth;

static NSHashTable *sToolbars;
static BOOL sBusy;
static const void *kWidthKey  = &kWidthKey;
static const void *kCenterKey = &kCenterKey;

// 屏幕坐标的键盘矩形 → 视图 v 的父视图坐标系
static CGRect kbRectInHost(UIView *v) {
    UIView *host = v.superview;
    UIWindow *win = v.window ?: host.window;
    if (!host || !win || !sHasKB) return CGRectNull;
    if (sKBScreen.size.width <= MIN_OK) return CGRectNull;
    CGRect inWin = [win convertRect:sKBScreen fromWindow:nil];   // 屏幕 → 窗口
    return [host convertRect:inWin fromView:win];                // 窗口 → 父视图
}

static CGFloat kbGuideWidth(UIView *v) {
    UIWindow *win = v.window;
    if (!win) return 0;
    if (@available(iOS 15.0, *)) {
        UIKeyboardLayoutGuide *g = win.keyboardLayoutGuide;
        if (!g) return 0;
        CGRect r = g.layoutFrame;
        if (r.size.width <= MIN_OK || r.size.height <= 0) return 0;
        return [win convertRect:r toView:v.superview].size.width;
    }
    return 0;
}

static CGFloat siblingKeyboardWidth(UIView *v) {
    UIView *host = v.superview;
    if (!host) return 0;
    CGFloat best = 0;
    for (UIView *sib in host.subviews) {
        if (sib == v || sib.hidden || sib.alpha < 0.01) continue;
        NSString *cn = NSStringFromClass([sib class]);
        if (![cn containsString:@"Keyboard"] && ![cn containsString:@"InputAssistant"]) continue;
        if (sib.frame.size.width > best) best = sib.frame.size.width;
    }
    return best;
}

// 兜底目标（拿不到键盘矩形时）
static CGFloat fallbackWidth(UIView *v) {
    UIView *host = v.superview;
    if (!host) return 0;
    CGFloat w = CGFLOAT_MAX;
    CGFloat hostW = host.bounds.size.width;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat guide = kbGuideWidth(v);
    CGFloat sib = siblingKeyboardWidth(v);
    if (hostW > MIN_OK) w = fmin(w, hostW);
    if (screenW > MIN_OK) w = fmin(w, screenW);
    if (guide > MIN_OK) w = fmin(w, guide);
    if (sib > MIN_OK) w = fmin(w, sib);
    if (sKBWidth > MIN_OK) w = fmin(w, sKBWidth);
    return (w == CGFLOAT_MAX) ? hostW : w;
}

#pragma mark - 三、SwiftUI 工具栏：贴进键盘矩形

static BOOL isScaled(UIView *s) { return fabs(s.transform.a - 1.0) > 0.002; }

static void reflowChildren(UIView *v, int depth) {
    if (depth > 6) return;
    v.clipsToBounds = YES;
    CGRect b = v.bounds;
    for (UIView *s in v.subviews) {
        if (isScaled(s)) { reflowChildren(s, depth + 1); continue; }
        if (s.frame.size.width > b.size.width + 0.5) {
            CGRect f = s.frame;
            f.origin.x = 0;
            f.size.width = b.size.width;
            s.frame = f;
            [s setNeedsLayout];
        }
        reflowChildren(s, depth + 1);
    }
}

static void scaleToFit(UIView *v) {
    CGFloat bw = v.bounds.size.width;
    if (bw <= 0) return;
    for (UIView *s in v.subviews) {
        if ([NSStringFromClass([s class]) containsString:@"HostingView"]) continue;
        CGFloat iw = s.bounds.size.width;
        if (iw <= 0) continue;
        if (iw > bw + 1.0) {
            CGFloat need = bw / iw;
            if (fabs(s.transform.a - need) > 0.002) {
                s.transform = CGAffineTransformMakeScale(need, 1.0);
                s.center = CGPointMake(v.bounds.origin.x + iw * need * 0.5, s.center.y);
            }
        } else if (isScaled(s)) {
            s.transform = CGAffineTransformIdentity;
        }
    }
}

static void applyViaConstraints(UIView *v, CGFloat target, UIView *host) {
    NSLayoutConstraint *wc = objc_getAssociatedObject(v, kWidthKey);
    NSLayoutConstraint *cc = objc_getAssociatedObject(v, kCenterKey);
    if (!wc) {
        for (NSLayoutConstraint *c in v.constraints) {
            if (c.firstItem == v && c.firstAttribute == NSLayoutAttributeWidth) { wc = c; break; }
        }
    }
    if (wc) { if (fabs(wc.constant - target) > 0.5) wc.constant = target; }
    else {
        wc = [NSLayoutConstraint constraintWithItem:v attribute:NSLayoutAttributeWidth
                                        relatedBy:NSLayoutRelationEqual toItem:nil
                                       attribute:NSLayoutAttributeNotAnAttribute
                                      multiplier:1 constant:target];
        wc.priority = 999;
        [v addConstraint:wc];
        objc_setAssociatedObject(v, kWidthKey, wc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!cc) {
        cc = [NSLayoutConstraint constraintWithItem:v attribute:NSLayoutAttributeCenterX
                                        relatedBy:NSLayoutRelationEqual toItem:host
                                       attribute:NSLayoutAttributeCenterX multiplier:1 constant:0];
        cc.priority = 999;
        [host addConstraint:cc];
        objc_setAssociatedObject(v, kCenterKey, cc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// root 内部所有后代在 root 坐标系里的并集（判断 SwiftUI 内容是否溢出）
static CGRect NGUnionIn(UIView *root) {
    CGRect u = CGRectNull;
    NSMutableArray *stack = [NSMutableArray arrayWithArray:root.subviews];
    NSInteger guard = 0;
    while (stack.count && guard++ < 2000) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if (!v.hidden && v.alpha > 0.01) {
            CGRect r = [v convertRect:v.bounds toView:root];
            u = CGRectIsNull(u) ? r : CGRectUnion(u, r);
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return u;
}

static void NGUnclip(UIView *v) {
    NSMutableArray *stack = [NSMutableArray arrayWithObject:v];
    NSInteger guard = 0;
    while (stack.count && guard++ < 2000) {
        UIView *x = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if (x.clipsToBounds) x.clipsToBounds = NO;
        [stack addObjectsFromArray:x.subviews];
    }
}

// 让 SwiftUI 那一排键完整落在键盘宽度内。
// 关键点：裁剪发生在 SwiftUI 自己的视图上（_ContentContainer clip=1，bounds 393，
// 而键排到 -8.67…401.67），所以先把 hosting 整棵子树的 clipsToBounds 关掉，
// 否则外层怎么缩放都补不回被切掉的那 9pt。
// 然后：hosting.bounds 放宽到整排需要的宽度 → 整体横向缩到 (键盘宽-6) → 居中。
static void fitHosting(UIView *v, UIView *hosting) {
    CGFloat target = v.bounds.size.width;
    if (target <= 2) return;

    NGUnclip(hosting);

    CGFloat W = hosting.bounds.size.width;
    if (W <= 1) W = target;
    CGRect u = NGUnionIn(hosting);
    if (CGRectIsNull(u) || u.size.width < 1) return;

    CGFloat need = fmax(W, u.size.width);          // 整排真正需要的宽度
    if (need > 4096) return;
    const CGFloat margin = 3.0;
    CGFloat inner = target - margin * 2;
    if (inner <= 1) return;

    // 先把 hosting 摊到 need 宽，让 SwiftUI 有机会按这个宽度排（并让并集稳定）
    if (fabs(W - need) > 0.5) {
        hosting.transform = CGAffineTransformIdentity;
        CGRect b = hosting.bounds;
        b.origin.x = 0;
        b.size.width = need;
        hosting.bounds = b;
        [hosting setNeedsLayout];
        [hosting layoutIfNeeded];
        CGRect u2 = NGUnionIn(hosting);
        if (!CGRectIsNull(u2) && u2.size.width > 1) {
            u = u2;
            need = fmax(need, u.size.width);
        }
    }

    CGFloat s = inner / need;
    if (s > 1.0) s = 1.0;
    CGFloat mid = u.origin.x + u.size.width * 0.5;
    CGFloat cx = target * 0.5 - s * (mid - need * 0.5);

    BOOL dS = fabs(hosting.transform.a - s) > 0.002;
    BOOL dC = fabs(hosting.center.x - cx) > 0.5;
    if (!dS && !dC) return;

    hosting.transform = CGAffineTransformMakeScale(s, 1.0);
    hosting.center = CGPointMake(cx, hosting.center.y);
}

static void applyAdaptive(UIView *v) {
    UIView *host = v.superview;
    if (!host) return;

    CGRect kb = kbRectInHost(v);
    CGFloat target; CGFloat x;
    if (!CGRectIsNull(kb)) {
        target = kb.size.width;
        x = kb.origin.x;                      // 与键盘左边缘严丝合缝
    } else {
        target = fallbackWidth(v);
        x = host.bounds.origin.x + (host.bounds.size.width - target) * 0.5;
    }
    if (target <= 0) return;

    if (v.translatesAutoresizingMaskIntoConstraints == NO) {
        applyViaConstraints(v, target, host);
    } else {
        CGRect f = v.frame;
        if (fabs(f.size.width - target) > 0.5 || fabs(f.origin.x - x) > 0.5) {
            sBusy = YES;
            f.origin.x = x;
            f.size.width = target;
            v.frame = f;
            sBusy = NO;
        }
    }

    sBusy = YES;
    reflowChildren(v, 0);

    // 只动 SwiftUI 的 hosting view（不能碰 UIKit 私有的 _UIInputViewContent，
    // 改它的 bounds 会让它自己跑到负 x）
    UIView *hosting = nil;
    for (UIView *s in v.subviews) {
        if ([NSStringFromClass([s class]) containsString:@"HostingView"]) { hosting = s; break; }
    }
    if (hosting) {
        if (fabs(hosting.bounds.origin.x) > 0.5) {
            CGRect cb = hosting.bounds;
            cb.origin.x = 0;
            hosting.bounds = cb;
        }
        [hosting setNeedsLayout];
        [hosting layoutIfNeeded];
    }

    // UIKit 私有内容视图（背景/毛玻璃）会按旧宽度跑到负 x，超出部分与键盘求交裁掉
    CGRect vb = v.bounds;
    for (UIView *s in v.subviews) {
        if (![NSStringFromClass([s class]) containsString:@"InputViewContent"]) continue;
        CGRect f = s.frame;
        if (f.origin.x < vb.origin.x - 0.5 || CGRectGetMaxX(f) > CGRectGetMaxX(vb) + 0.5) {
            CGFloat nx = fmax(f.origin.x, vb.origin.x);
            CGFloat nr = fmin(CGRectGetMaxX(f), CGRectGetMaxX(vb));
            if (nr - nx > 1.0) {
                f.origin.x = nx;
                f.size.width = nr - nx;
                s.frame = f;
            }
        }
    }

    scaleToFit(v);
    if (hosting) fitHosting(v, hosting);
    sBusy = NO;
}

static void (*origSetFrame)(id, SEL, CGRect);
static void fixSetFrame(id self, SEL _cmd, CGRect f) {
    if (!sBusy) {
        UIView *v = (UIView *)self;
        UIView *host = v.superview;
        CGRect kb = host ? kbRectInHost(v) : CGRectNull;
        CGFloat target = 0;
        if (!CGRectIsNull(kb)) { target = kb.size.width; f.origin.x = kb.origin.x; }
        else if (host) { target = fallbackWidth(v); }
        if (target > 0 && f.size.width > target + 0.5) f.size.width = target;
    }
    if (origSetFrame) origSetFrame(self, _cmd, f);
}

static void (*origToolbarLayout)(id, SEL);
static void fixToolbarLayout(id self, SEL _cmd) {
    if (origToolbarLayout) origToolbarLayout(self, _cmd);
    UIView *v = (UIView *)self;
    if (!v.superview) return;
    if (sToolbars) [sToolbars addObject:v];
    if (!sBusy) applyAdaptive(v);
}

#pragma mark - 四、SwiftTerm.TerminalAccessory（按钮排）等比压缩

static void (*origAccLayout)(id, SEL);
static BOOL sAccBusy;

static void fixAccLayout(id self, SEL _cmd) {
    if (origAccLayout) origAccLayout(self, _cmd);
    if (sAccBusy) return;

    UIView *v = (UIView *)self;
    NSArray<UIView *> *subs = v.subviews;
    if (subs.count < 2) return;
    CGFloat bw = v.bounds.size.width;
    if (bw <= 0) return;

    CGRect kb = kbRectInHost(v);
    CGFloat fit = CGRectIsNull(kb) ? bw : fmin(bw, kb.size.width);

    NSArray<UIView *> *ordered =
        [subs sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
            if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
            return NSOrderedSame;
        }];

    CGFloat minX = CGFLOAT_MAX, maxX = -CGFLOAT_MAX;
    for (UIView *s in ordered) {
        minX = fmin(minX, s.frame.origin.x);
        maxX = fmax(maxX, CGRectGetMaxX(s.frame));
    }
    CGFloat span = maxX - minX;
    if (span <= fit + 0.5) return;

    CGFloat k = (fit - 2.0) / span;
    if (k <= 0.2) return;
    sAccBusy = YES;
    CGFloat bx = v.bounds.origin.x + 1.0;
    for (UIView *s in ordered) {
        CGRect f = s.frame;
        f.origin.x = bx + (f.origin.x - minX) * k;
        f.size.width = f.size.width * k;
        s.frame = f;
    }
    sAccBusy = NO;
}

#pragma mark - 五、终端正文：宽度贴合可视区，左右留白

// 终端正文是 TerminalTextView（UITextView），列数由
// TerminalSessionViewController.updateScreenSize 按
// textView.frame.size.width / glyphWidth 算出。
// 视图一旦比窗口可视宽度宽，就会多算 1 列：整行排到屏幕外，
// 右端字符被窗口裁掉（长行看起来“被边框挡住”）。
// 处理：在布局阶段把正文视图收进可视宽度内，左右各留白，
// 列数随之按收窄后的宽度重算，正文不再越界。
//
// 3.0.7：不再改视图宽度（改宽度 = 改列数 = 动 pty = 重排历史输出，
// SwiftTerm 3.0b1 的重排会把换行处的字符吃掉，就是用户截图里
// “DynamicLibrarie / 没有” 少掉 “s:” 那种丢字）。
// 现在视图宽度保持 App 原生（列数、pty 全程不变），左右空白靠
// textContainerInset 给，行宽靠逐字符字距压回“目标格宽”，
// 于是既没有重排、也不会有字符被裁掉。
static const CGFloat kTermInset = 8.0;        // 正文左右各留的空白
static BOOL sTermBusy;
static NSHashTable *sTermViews;
static BOOL sTermNeedRecount;
static int sRecountCount;

static void NGFitTerminalView(UIView *tv);
static void NGMeasureFont(UIFont *font, CGFloat *cell, CGFloat *wide);

// 沿响应链找回控制器（正文视图 -> keyInput -> ... -> VC）
static UIViewController *NGViewControllerFor(UIView *v) {
    UIResponder *r = v;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
        r = [r nextResponder];
    }
    return nil;
}

// 只把正文视图调窄还不够：App 的列数（updateScreenSize）只在
// viewWillLayoutSubviews / viewSafeAreaInsetsDidChange / traitCollectionDidChange
// 里重算，而且读的是 textView.frame.size.width。
// 3.0.7 起不再改宽度，所以这里默认不触发；保留逻辑只用于“曾经被改过宽度”的
// 极个别情况（rotated / split view 后视图被别人改了），避免列数和视图对不上。
static void NGScheduleGridRecount(UIView *tv) {
    if (!tv || !sTermNeedRecount || sRecountCount > 16) return;
    sTermNeedRecount = NO;
    sRecountCount++;
    __weak UIView *weakTV = tv;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIView *v = weakTV;
        if (!v || !v.superview) return;
        UIViewController *vc = NGViewControllerFor(v);
        if (!vc) return;
        if ([vc respondsToSelector:@selector(viewSafeAreaInsetsDidChange)]) {
            [vc viewSafeAreaInsetsDidChange];
        }
        [vc.view setNeedsLayout];
        [vc.view layoutIfNeeded];
        NGFitTerminalView(v);
    });
}

static CGFloat NGVisibleWidth(UIView *v) {
    CGFloat w = CGFLOAT_MAX;
    UIWindow *win = v.window;
    if (win && win.bounds.size.width > 1) w = fmin(w, win.bounds.size.width);
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    if (sw > 1) w = fmin(w, sw);
    UIView *sv = v.superview;
    if (sv && sv.bounds.size.width > 1) w = fmin(w, sv.bounds.size.width);
    return w;
}

// 正文视图的“可用排版宽度”：不动 frame，靠左右内边距把正文挤进可视区。
static CGFloat NGTextAvailWidth(UITextView *u) {
    CGFloat w = u.bounds.size.width;
    if (!(w > 1)) w = NGVisibleWidth(u);
    if (!(w > 1) || w >= CGFLOAT_MAX) return 0;
    return w - kTermInset * 2.0 - 1.0;    // 多留 1pt 余量，避免刚好顶边被折/裁
}

// iOS 16 的 UITextView 默认走 TextKit 2。这个 App（3.0b1，2022 年）是给 TextKit 1 写的：
// TerminalTextView 在 init 里设 textContainer.lineBreakMode = .byClipping，正文列数也按
// textContainer 算。TextKit 2 下 textContainer 的 lineBreakMode / size / widthTracksTextView
// 全部失效，超宽的行不会折行，直接被边界裁掉——就是右侧字符消失的那一截。
// 碰一次 layoutManager 会让 UITextView 回落到 TextKit 1（Apple 官方兼容路径），
// 容器设置才重新生效。切换是一次性的，放到下一个主队列循环里做，避免在布局中途换引擎。
static NSHashTable *sTK1Views;

static void NGForceTextKit1(UITextView *u) {
    if (!u || ![u isKindOfClass:[UITextView class]]) return;
    if (!sTK1Views) sTK1Views = [NSHashTable weakObjectsHashTable];
    if ([sTK1Views containsObject:u]) return;
    [sTK1Views addObject:u];
    __weak UITextView *weakView = u;
    dispatch_async(dispatch_get_main_queue(), ^{
        UITextView *v = weakView;
        if (!v) return;
        (void)[v layoutManager];      // 触发 TextKit 1 回落
        NSAttributedString *cur = v.attributedText;
        v.textContainer.widthTracksTextView = YES;
        v.textContainer.lineFragmentPadding = 0;
        v.textContainer.lineBreakMode = NSLineBreakByCharWrapping;
        if (cur.length) v.attributedText = cur;   // 用新引擎重新排版
        [v setNeedsLayout];
        NGFitTerminalView(v);
    });
}

static void NGFitTerminalView(UIView *tv) {
    if (!tv || tv.hidden) return;
    if (sTermViews) [sTermViews addObject:tv];
    sTermBusy = YES;

    // 关键：这里不再改 tv.frame。
    // frame 一改，App 的 updateScreenSize 就会算出新的列数，进而 resize pty；
    // SwiftTerm 3.0b1 在重排历史输出时会把换行处的字符丢掉（截图里
    // “DynamicLibrarie” 后面少 “s:” 就是这么来的）。保持原生宽度，
    // 列数 / pty 全程不变，就不会有重排。
    if ([tv isKindOfClass:[UITextView class]]) {
        UITextView *u = (UITextView *)tv;
        // 左右空白用内边距给：容器宽度跟着内边距收，正文行宽由字距压到
        // “可用宽 / 列数” 的目标格宽（见 NGNormalizeCells）。
        UIEdgeInsets in = u.textContainerInset;
        if (fabs(in.left - kTermInset) > 0.1 || fabs(in.right - kTermInset) > 0.1 ||
            fabs(in.top) > 0.1 || fabs(in.bottom) > 0.1) {
            u.textContainerInset = UIEdgeInsetsMake(0, kTermInset, 0, kTermInset);
        }
        // 这个 App 是给 TextKit 1 写的：TerminalTextView 在 init 里设
        // textContainer.lineBreakMode = .byClipping，列数也按 textContainer 算。
        // 但它用 TerminalTextView(frame:textContainer: nil) 创建视图，iOS 16 上默认走
        // TextKit 2 —— textContainer 的 lineBreakMode / size / widthTracksTextView
        // 全部失效，超宽的行直接按边界裁掉（右侧字符消失）。
        // 碰一次 layoutManager 会让 UITextView 回落到 TextKit 1，容器设置才重新生效。
        NGForceTextKit1(u);
        u.textContainer.widthTracksTextView = YES;
        // 终端输出里大量无空格长串（路径、UUID）。默认按词换行遇到这种串会整段
        // 溢出容器、被右边界裁掉；改成按字符断行，长串会折行而不是被切。
        if (u.textContainer.lineBreakMode != NSLineBreakByCharWrapping) {
            u.textContainer.lineBreakMode = NSLineBreakByCharWrapping;
        }
        // 容器宽度 = 视图宽 − 左右内边距 − contentInset（App 会把
        // 除不尽的零头塞进 contentInset.right），字距归一时用的就是它。
        CGFloat avail = u.bounds.size.width - u.textContainerInset.left - u.textContainerInset.right
                      - u.contentInset.left - u.contentInset.right;
        if (avail > 1) {
            CGSize cs = u.textContainer.size;
            if (fabs(cs.width - avail) > 0.5) {
                cs.width = avail;
                u.textContainer.size = cs;
            }
        }
    }
    sTermBusy = NO;
}

// 找到 keyInput 里的正文视图并收边
static void NGFitTerminalIn(UIView *root) {
    if (!root) return;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:root];
    NSInteger guard = 0;
    while (stack.count && guard++ < 400) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if ([NSStringFromClass([v class]) containsString:@"TerminalTextView"]) {
            NGFitTerminalView(v);
            return;
        }
        [stack addObjectsFromArray:v.subviews];
    }
}

#pragma mark - 五之二、把每行压到「可用宽 / 列数」的格宽

// 正文每一行都是按 terminal.cols 个格子拼出来的：普通字符 1 格，
// 全角字符占 cell j（字符本体）+ cell j+1（SwiftTerm 里是 "\0"，StringSupplier 写成空格）。
// SwiftTerm 完全不管字形宽度：中文按字体推进画出来是 2.65 格，一行 10 个汉字就多出
// 30pt，行尾被裁；而 ASCII 一格是 6.14pt，正好把 393pt 的屏幕铺满，两侧一点空白都没有。
//
// 3.0.7 的做法：**逐字符改字距（NSKernAttributeName）**，让每个字符的推进 = 目标格宽
// （= 可用宽 / 列数）。这样
//   · 整行宽度恰好 = 可用宽，右侧不会再多出半格被裁；
//   · 我们把视图左右各留 8pt 内边距，字形自然从 8pt 起、到 385pt 止，
//     两侧都是干净的空白（原来是 0 / 393 顶死）；
//   · 列数、pty 一个都不动 —— 不 resize 就不会有重排，也就不会丢字符。
// 单格宽（"A" 的 CTLine 宽度）和全角推进（"中"）都按字体实测，换字体自动跟着变。
static Class sTermTVClass;

static BOOL NGIsWide(unichar c) {
    if (c < 0x1100) return NO;
    return (c <= 0x115F)                                  // Hangul Jamo
        || c == 0x2329 || c == 0x232A
        || (c >= 0x2E80 && c <= 0xA4CF && c != 0x303F)    // CJK 部首/汉字/假名/注音/谚文
        || (c >= 0xAC00 && c <= 0xD7A3)                    // Hangul 音节
        || (c >= 0xF900 && c <= 0xFAFF)                    // CJK 兼容汉字
        || (c >= 0xFE10 && c <= 0xFE19)                    // 竖排标点
        || (c >= 0xFE30 && c <= 0xFE6F)                    // CJK 兼容形式
        || (c >= 0xFF00 && c <= 0xFF60)                    // 全角 ASCII
        || (c >= 0xFFE0 && c <= 0xFFE6);                   // 全角符号
}

static CGFloat NGLineWidth(NSString *s, UIFont *font) {
    if (!s.length) return 0;
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:s
                                                           attributes:@{ NSFontAttributeName: font }];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)a);
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return w;
}

// 同一字体只量一次（正文里 regular / bold / italic 会交替出现，所以用 8 槽小缓存）：
// 单格宽度（"A" 的排版宽度，和 App 的 FontMetrics 一致）与全角字形推进（"中"）
static UIFont *sFontCacheKeys[8];
static CGFloat sFontCacheCell[8];
static CGFloat sFontCacheWide[8];
static int sFontCacheCount;

static void NGMeasureFont(UIFont *font, CGFloat *cell, CGFloat *wide) {
    if (!font) font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    for (int i = 0; i < sFontCacheCount; i++) {
        if (sFontCacheKeys[i] == font) {
            if (cell) *cell = sFontCacheCell[i];
            if (wide) *wide = sFontCacheWide[i];
            return;
        }
    }
    CGFloat c = NGLineWidth(@"A", font);
    CGFloat w = NGLineWidth(@"中", font);
    int slot;
    if (sFontCacheCount < 8) {
        slot = sFontCacheCount++;
    } else {
        slot = 0;   // 满了就覆盖第 0 槽，够用
    }
    sFontCacheKeys[slot] = font;
    sFontCacheCell[slot] = c;
    sFontCacheWide[slot] = w;
    if (cell) *cell = c;
    if (wide) *wide = w;
}

// 首行 "\n" 之前的字符数就是列数（StringSupplier 每行恰好 cols 个字符 + "\n"）
static NSInteger NGTermColumns(NSString *s) {
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        if ([s characterAtIndex:i] == '\n') return (NSInteger)i;
    }
    if (n >= 10 && n <= 400) return (NSInteger)n;   // 只有一行、末尾没换行
    return 0;
}

// 单个字符的推进宽度：ASCII 用实测单格，全角用实测全角，其它（€、×、· 等）实测一次缓存
static CGFloat NGAdvanceForChar(unichar c, UIFont *font, CGFloat cell, CGFloat wide) {
    if (c < 0x80) return cell;
    if (NGIsWide(c)) return wide;
    static unichar sCacheChar[16];
    static CGFloat sCacheAdv[16];
    static int sCacheN;
    for (int i = 0; i < sCacheN; i++) {
        if (sCacheChar[i] == c) return sCacheAdv[i];
    }
    CGFloat adv = NGLineWidth([NSString stringWithCharacters:&c length:1], font);
    if (adv <= 0) adv = cell;
    if (sCacheN < 16) {
        sCacheChar[sCacheN] = c;
        sCacheAdv[sCacheN] = adv;
        sCacheN++;
    }
    return adv;
}

static NSAttributedString *NGNormalizeCells(NSAttributedString *src, UITextView *tv) {
    NSUInteger len = src.length;
    if (!len) return src;
    NSString *str = src.string;
    if (!str) return src;

    NSInteger cols = NGTermColumns(str);
    if (cols < 8) return src;

    CGFloat avail = NGTextAvailWidth(tv);
    if (!(avail > 100)) return src;

    // 目标格宽：整行（cols 格）正好落进左右各留白 8pt 的可用宽里
    CGFloat effCell = avail / (CGFloat)cols;

    NSMutableAttributedString *out = nil;
    NSUInteger i = 0;
    while (i < len) {
        NSRange eff = NSMakeRange(0, 0);
        UIFont *font = [src attribute:NSFontAttributeName atIndex:i effectiveRange:&eff];
        NSUInteger end = NSMaxRange(eff);
        if (end <= i) end = len;

        CGFloat cell = 0, wide = 0;
        NGMeasureFont(font, &cell, &wide);
        if (!(cell > 0.5)) { i = end; continue; }

        // 同一字距的连续字符合成一段，避免每个字符都 addAttribute
        NSUInteger runStart = NSNotFound;
        CGFloat runKern = 0;
        for (NSUInteger k = i; k <= end; k++) {
            CGFloat kern = 0;
            if (k < end) {
                unichar c = [str characterAtIndex:k];
                if (c == '\n') {
                    kern = 0;                       // 换行符不参与字距
                } else {
                    kern = effCell - NGAdvanceForChar(c, font, cell, wide);
                    if (fabs(kern) < 0.02) kern = 0;
                }
            }
            BOOL same = (k < end) && (runStart != NSNotFound) && (fabs(kern - runKern) < 0.01);
            if (!same && runStart != NSNotFound) {
                if (fabs(runKern) > 0.01) {
                    if (!out) out = [src mutableCopy];
                    [out addAttribute:NSKernAttributeName
                                value:@(runKern)
                                range:NSMakeRange(runStart, k - runStart)];
                }
                runStart = NSNotFound;
            }
            if (!same && k < end) {
                runStart = k;
                runKern = kern;
            }
        }
        i = end;
    }
    return out ?: src;
}

static void (*origSetAttributedText)(id, SEL);
static void fixSetAttributedText(id self, SEL _cmd, NSAttributedString *text) {
    NSAttributedString *out = text;
    if (text.length && sTermTVClass && [self isKindOfClass:sTermTVClass]) {
        out = NGNormalizeCells(text, (UITextView *)self);
    }
    if (origSetAttributedText) {
        ((void (*)(id, SEL, NSAttributedString *))origSetAttributedText)(self, _cmd, out);
    }
}

static void (*origTVLayout)(id, SEL);
static void fixTVLayout(id self, SEL _cmd) {    if (origTVLayout) origTVLayout(self, _cmd);
    if (sTermBusy) return;
    NGFitTerminalView((UIView *)self);
    NGScheduleGridRecount((UIView *)self);
}

static void (*origKILayout)(id, SEL);
static void fixKILayout(id self, SEL _cmd) {
    if (!sTermBusy) {
        NGFitTerminalIn((UIView *)self);
        NGScheduleGridRecount(((UIView *)self).superview);
    }
    if (origKILayout) origKILayout(self, _cmd);
    if (!sTermBusy) NGFitTerminalIn((UIView *)self);
}

static void (*origVCWillLayout)(id, SEL);
static void startTicker(void);
static BOOL sTermTickStarted;

static void fixVCWillLayout(id self, SEL _cmd) {
    if (!sTermBusy) NGFitTerminalIn([(UIViewController *)self view]);
    if (origVCWillLayout) origVCWillLayout(self, _cmd);
    if (sTermNeedRecount && !sTermBusy) {
        // 宽度刚被收窄，本轮的 updateScreenSize 可能还是按旧宽度算的，催一次重算
        NGScheduleGridRecount([(UIViewController *)self view]);
    }
    if (!sTermTickStarted) { sTermTickStarted = YES; startTicker(); }
}

#pragma mark - 六、闭环重贴（1.5 秒逐帧，打赢 Auto Layout）

@interface NGFTicker : NSObject
- (void)tick:(CADisplayLink *)link;
@end

static CADisplayLink *sLink;
static int sTicks;

@implementation NGFTicker
- (void)tick:(CADisplayLink *)link {
    for (UIView *v in sToolbars.allObjects) {
        if (!v.superview) continue;
        applyAdaptive(v);
    }
    for (UIView *v in sTermViews.allObjects) {
        if (!v.superview) continue;
        NGFitTerminalView(v);
        NGScheduleGridRecount(v);
    }
    if (++sTicks > 90) { [link invalidate]; sLink = nil; }
}
@end

static void startTicker(void) {
    if (sLink) { sTicks = 0; return; }
    NGFTicker *t = [NGFTicker new];
    sLink = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)];
    [sLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    sTicks = 0;
}

#pragma mark - 七、键盘事件

static void keyboardChanged(NSNotification *note) {
    CGRect f = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    if (f.size.width > 0) { sKBScreen = f; sHasKB = YES; sKBWidth = f.size.width; }
    for (UIView *v in sToolbars.allObjects) { [v setNeedsLayout]; [v layoutIfNeeded]; }
    startTicker();
}

#pragma mark - 八、安装

static void hookPair(Class cls, SEL getter, SEL setter, IMP newGet, IMP newSet,
                     UIKeyboardType (**origGet)(id, SEL),
                     void (**origSet)(id, SEL, UIKeyboardType)) {
    if (!cls) return;
    Method g = class_getInstanceMethod(cls, getter);
    if (g && origGet) {
        *origGet = (UIKeyboardType (*)(id, SEL))method_getImplementation(g);
        method_setImplementation(g, newGet);
    }
    Method s = setter ? class_getInstanceMethod(cls, setter) : NULL;
    if (s && origSet) {
        *origSet = (void (*)(id, SEL, UIKeyboardType))method_getImplementation(s);
        method_setImplementation(s, newSet);
    }
}

static BOOL hookLayout(Class cls, void (**store)(id, SEL), IMP newImp) {
    if (!cls) return NO;
    Method l = class_getInstanceMethod(cls, @selector(layoutSubviews));
    if (!l) return NO;
    *store = (void (*)(id, SEL))method_getImplementation(l);
    method_setImplementation(l, newImp);
    return YES;
}

// Swift 里 override 的 @objc 方法：子类没实现就补一条，实现了就换实现
static BOOL hookObjCMethod(Class cls, SEL sel, IMP newImp, void (**orig)(id, SEL)) {
    if (!cls) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    *orig = (void (*)(id, SEL))method_getImplementation(m);
    if (!class_addMethod(cls, sel, newImp, method_getTypeEncoding(m))) {
        method_setImplementation(m, newImp);
    }
    return YES;
}

__attribute__((constructor))
static void NewTermGlobeFixInit(void) {
    sToolbars = [NSHashTable weakObjectsHashTable];
    sTermViews = [NSHashTable weakObjectsHashTable];

    hookPair([UITextField class], @selector(keyboardType), @selector(setKeyboardType:),
             (IMP)fixFieldGet, (IMP)fixFieldSet, &origFieldGet, &origFieldSet);
    hookPair([UITextView class], @selector(keyboardType), @selector(setKeyboardType:),
             (IMP)fixViewGet, (IMP)fixViewSet, &origViewGet, &origViewSet);

    Class tb = NSClassFromString(@"_TtC7NewTerm13TextInputBase");
    if (tb) hookPair(tb, @selector(keyboardType), NULL, (IMP)fixNTGet, NULL, &origNTGet, NULL);

    Class bar = NSClassFromString(@"_TtC7NewTerm24KeyboardToolbarInputView");
    hookLayout(bar, &origToolbarLayout, (IMP)fixToolbarLayout);
    if (bar) {
        Method f = class_getInstanceMethod(bar, @selector(setFrame:));
        if (f) {
            origSetFrame = (void (*)(id, SEL, CGRect))method_getImplementation(f);
            method_setImplementation(f, (IMP)fixSetFrame);
        }
    }

    Class tvCls = NSClassFromString(@"_TtC7NewTerm16TerminalTextView");
    sTermTVClass = tvCls;
    hookLayout(tvCls, &origTVLayout, (IMP)fixTVLayout);
    // 正文文本入口：拦 attributedText，把全角字符宽度压回 2 格
    hookObjCMethod([UITextView class], @selector(setAttributedText:),
                   (IMP)fixSetAttributedText, &origSetAttributedText);

    Class kiCls = NSClassFromString(@"_TtC7NewTerm16TerminalKeyInput");
    hookLayout(kiCls, &origKILayout, (IMP)fixKILayout);

    Class vcCls = NSClassFromString(@"_TtC7NewTerm29TerminalSessionViewController");
    hookObjCMethod(vcCls, @selector(viewWillLayoutSubviews), (IMP)fixVCWillLayout, &origVCWillLayout);

    Class acc = NSClassFromString(@"SwiftTerm.TerminalAccessory");
    if (!acc) acc = NSClassFromString(@"_TtC9SwiftTerm17TerminalAccessory");
    hookLayout(acc, &origAccLayout, (IMP)fixAccLayout);

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *n in @[UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                          UIKeyboardWillShowNotification, UIKeyboardDidShowNotification,
                          UIKeyboardWillHideNotification, UIKeyboardDidHideNotification,
                          UIDeviceOrientationDidChangeNotification]) {
        [nc addObserverForName:n object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) { keyboardChanged(note); }];
    }
}
