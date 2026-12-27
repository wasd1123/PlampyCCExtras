/**
 * PlampyCCExtras 1.0.15 — 链接模块布局 (2x3 / 1x4) 完整移植自 CCBeautyAll 5.2.0-14
 *
 * 与 CCBeautyAll 的 kongzhimeihua.dylib 完全同构（逐项对齐反汇编 0x209f0 / 0x20d98 /
 * 0x20eb8 / 0x21948 / 0x21c68 / 0x21cac / 0x21cec）：
 *
 *  1. -[CCUIModuleSettingsManager moduleSettingsForModuleIdentifier:prototypeSize:]
 *     当 identifier == "com.apple.control-center.ConnectivityModule" 且开关打开：
 *       mode == 0 -> CCUIModuleSettings 布局尺寸 (2,3)
 *       mode != 0 -> CCUIModuleSettings 布局尺寸 (4,1)
 *     注意：这里的 size 是“两个 64 位整数”的结构体（arm64 下走 x 寄存器），
 *     不是 CGSize(double) —— 用 CGSize 传参会写出非法行列数导致 SpringBoard 崩溃。
 *
 *  2. 等 CCUIConnectivityModuleViewController 加载后（NSBundleDidLoadNotification +
 *     定时重试）安装：
 *       - viewWillLayoutSubviews 重排按钮网格（仅折叠状态、非 isExpanded）
 *       - 合成 numOfColsCompressed：开关打开时 mode != 0 -> 5，否则 2
 *       - 合成 numOfRowsCompressed：开关打开时 mode != 0 -> 1，否则 3
 *
 *  3. -[CCUIConnectivityAirDropViewController buttonTapped:]
 *     折叠状态下点击连通性按钮时展开模块。
 *
 * 偏好域：com.misakaproject.plampyCC
 *   ccbConnectivityLayoutEnabled (Bool)          开关
 *   ccbConnectivityLayoutMode    (Number/String) 0 = 2x3, 1 = 1x4（未设置默认 1）
 * 兼容旧键 kLinkModuleLayoutEnabled / kLinkModuleLayoutMode /
 * kCceConnectivityLayoutEnabled / kCceConnectivityLayoutMode。
 *
 * 说明：本实现全部用标准 Objective-C 消息发送（不用 C 里可变参数原型调
 * objc_msgSend），CGSize/CGRect 使用系统真类型（double），避免 ABI 错位。
 */

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>

#define PLCC_DOMAIN CFSTR("com.misakaproject.plampyCC")
#define PLCC_CONNECTIVITY_ID @"com.apple.control-center.ConnectivityModule"
#define PLCC_RELOAD_NAME "com.misakaproject.plampyCC/ReloadPrefs"

// ---------------------------------------------------------------------------
// 日志（/var/mobile/Library/Preferences/plcconn_extras.log）
// ---------------------------------------------------------------------------
static void plcc_log(const char *fmt, ...) {
    char msg[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(msg, sizeof(msg), fmt, ap);
    va_end(ap);

    FILE *fp = fopen("/var/mobile/Library/Preferences/plcconn_extras.log", "a");
    if (!fp) fp = fopen("/tmp/plcconn_extras.log", "a");
    if (fp) {
        fprintf(fp, "[PLCConn] %s\n", msg);
        fclose(fp);
    }
}

// ---------------------------------------------------------------------------
// 私有类型 / 类声明
// ---------------------------------------------------------------------------
// CCUIModuleSettings 的布局尺寸：两个 64 位整数，按 arm64 ABI 用 x 寄存器传递，
// 绝不是 CGSize(double)。
typedef struct {
    unsigned long a;
    unsigned long b;
} PLCCGridSize;

@interface CCUIModuleSettings : NSObject
- (id)initWithPortraitLayoutSize:(PLCCGridSize)portrait landscapeLayoutSize:(PLCCGridSize)landscape;
@end

@interface CCConnectivityModuleVC : UIViewController
- (BOOL)isExpanded;
- (BOOL)_isPortrait;
- (NSArray *)portraitButtonViewControllers;
- (NSArray *)landscapeButtonViewControllers;
- (CGSize)_compressedButtonSize;
- (long)numOfColsCompressed;
- (long)numOfRowsCompressed;
@end

@interface CCContentModuleContainerVC : UIViewController
- (BOOL)isExpanded;
- (void)expandModule;
@end

static BOOL gEnabled = NO;
static long gMode = 1;

static BOOL gHookedSettingsMgr = NO;
static BOOL gHookedConnVC = NO;
static BOOL gHookedAirDrop = NO;
static BOOL gLoggedLayout = NO;

static id (*orig_moduleSettings)(id, SEL, id, PLCCGridSize) = NULL;
static void (*orig_viewWillLayout)(id, SEL) = NULL;
static void (*orig_buttonTapped)(id, SEL, id) = NULL;

// ---------------------------------------------------------------------------
// 偏好读取
// ---------------------------------------------------------------------------
static CFPropertyListRef plcc_copy_pref(CFStringRef key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, PLCC_DOMAIN);
    if (v) return v;
    // 兼容旧键
    static CFStringRef legacyKeys[] = {
        CFSTR("kLinkModuleLayoutEnabled"),
        CFSTR("kLinkModuleLayoutMode"),
        CFSTR("kCceConnectivityLayoutEnabled"),
        CFSTR("kCceConnectivityLayoutMode"),
    };
    BOOL keyIsMode = CFStringFind(key, CFSTR("Mode"), 0).location != kCFNotFound;
    for (size_t i = 0; i < sizeof(legacyKeys) / sizeof(legacyKeys[0]); i++) {
        CFStringRef k = legacyKeys[i];
        BOOL legacyIsMode = CFStringFind(k, CFSTR("Mode"), 0).location != kCFNotFound;
        if (legacyIsMode != keyIsMode) continue;
        v = CFPreferencesCopyAppValue(k, PLCC_DOMAIN);
        if (v) return v;
    }
    return NULL;
}

static BOOL plcc_bool_from_value(CFPropertyListRef v) {
    if (!v) return NO;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)v) ? YES : NO;
    if (t == CFNumberGetTypeID()) {
        int n = 0;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &n)) return n != 0;
        return NO;
    }
    if (t == CFStringGetTypeID()) return CFStringGetIntValue((CFStringRef)v) != 0;
    return NO;
}

static long plcc_long_from_value(CFPropertyListRef v, long fallback) {
    if (!v) return fallback;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFNumberGetTypeID()) {
        long n = fallback;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberLongType, &n)) return n;
        return fallback;
    }
    if (t == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)v) ? 1 : 0;
    if (t == CFStringGetTypeID()) return (long)CFStringGetIntValue((CFStringRef)v);
    return fallback;
}

static void plcc_refresh_prefs(void) {
    CFPropertyListRef ve = plcc_copy_pref(CFSTR("ccbConnectivityLayoutEnabled"));
    BOOL en = plcc_bool_from_value(ve);
    if (ve) CFRelease(ve);

    CFPropertyListRef vm = plcc_copy_pref(CFSTR("ccbConnectivityLayoutMode"));
    long mode = plcc_long_from_value(vm, 1); // 未设置默认 1（1x4），与设置页默认一致
    if (vm) CFRelease(vm);

    gEnabled = en;
    gMode = mode;
}

static inline long plcc_cols(void) {
    if (!gEnabled) return 2;
    return (gMode != 0) ? 5 : 2;
}

static inline long plcc_rows(void) {
    if (!gEnabled) return 2;
    return (gMode != 0) ? 1 : 3;
}

// ---------------------------------------------------------------------------
// Hook 1: CCUIModuleSettingsManager
// ---------------------------------------------------------------------------
static id plcc_moduleSettings(id self, SEL _cmd, id identifier, PLCCGridSize prototypeSize) {
    @try {
        plcc_refresh_prefs();
        if (gEnabled && [identifier isKindOfClass:[NSString class]] &&
            [(NSString *)identifier isEqualToString:PLCC_CONNECTIVITY_ID]) {
            PLCCGridSize s = (gMode == 0) ? (PLCCGridSize){2, 3} : (PLCCGridSize){4, 1};
            Class cls = objc_getClass("CCUIModuleSettings");
            if (cls) {
                id obj = [(CCUIModuleSettings *)[cls alloc]
                    initWithPortraitLayoutSize:s landscapeLayoutSize:s];
                if (obj) return obj;
            }
        }
    } @catch (NSException *e) {
        plcc_log("moduleSettings exception: %s", [[e description] UTF8String]);
    }
    if (orig_moduleSettings) return orig_moduleSettings(self, _cmd, identifier, prototypeSize);
    return nil;
}

// ---------------------------------------------------------------------------
// Hook 2: CCUIConnectivityModuleViewController
// ---------------------------------------------------------------------------
static long plcc_numOfCols(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return plcc_cols();
}

static long plcc_numOfRows(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return plcc_rows();
}

static void plcc_viewWillLayoutSubviews(id self, SEL _cmd) {
    @try {
        if (orig_viewWillLayout) orig_viewWillLayout(self, _cmd);

        plcc_refresh_prefs();
        if (!gEnabled) return;

        CCConnectivityModuleVC *vc = (CCConnectivityModuleVC *)self;
        if ([vc isExpanded]) return;

        NSArray *btns = nil;
        if ([vc _isPortrait]) btns = [vc portraitButtonViewControllers];
        else btns = [vc landscapeButtonViewControllers];
        if (![btns isKindOfClass:[NSArray class]]) return;

        CGSize btnSize = [vc _compressedButtonSize];
        CGFloat bw = btnSize.width;
        CGFloat bh = btnSize.height;

        long cols = plcc_cols();
        long rows = plcc_rows();
        NSUInteger count = [btns count];
        if ((NSUInteger)cols > count) cols = (long)count;
        if (cols < 1 || rows < 1) return;

        UIView *view = [vc view];
        if (!view) return;
        CGRect b = [view bounds];
        CGFloat W = b.size.width;
        CGFloat H = b.size.height;
        if (W <= 0 || H <= 0 || bw <= 0 || bh <= 0) return;

        CGFloat gapX = (W - bw * (CGFloat)cols) / (CGFloat)(cols + 1);
        CGFloat gapY = (H - bh * (CGFloat)rows) / (CGFloat)(rows + 1);

        long total = cols * rows;
        long n = ((long)count < total) ? (long)count : total;

        long rowOff = 0;
        for (long r = 0; r < rows; r++) {
            for (long c = 0; c < cols; c++) {
                long idx = rowOff + c;
                if (idx >= n) break;
                id bvc = [btns objectAtIndex:(NSUInteger)idx];
                if (!bvc) continue;
                UIView *bv = [bvc view];
                if (!bv) continue;
                [bv setAlpha:1.0];
                CGFloat x = bw * (CGFloat)c + gapX * (CGFloat)(c + 1);
                CGFloat y = bh * (CGFloat)r + gapY * (CGFloat)(r + 1);
                [bv setFrame:CGRectMake(x, y, bw, bh)];
            }
            rowOff += cols;
        }

        if (!gLoggedLayout) {
            gLoggedLayout = YES;
            plcc_log("layout applied: cols=%ld rows=%ld btn=%.1fx%.1f bounds=%.1fx%.1f count=%lu mode=%ld",
                     cols, rows, (double)bw, (double)bh, (double)W, (double)H,
                     (unsigned long)count, gMode);
        }
    } @catch (NSException *e) {
        plcc_log("viewWillLayoutSubviews exception: %s", [[e description] UTF8String]);
    }
}

// ---------------------------------------------------------------------------
// Hook 3: CCUIConnectivityAirDropViewController buttonTapped:
// ---------------------------------------------------------------------------
static void plcc_buttonTapped(id self, SEL _cmd, id sender) {
    @try {
        plcc_refresh_prefs();
        if (gEnabled && [[UIDevice currentDevice] userInterfaceIdiom] != UIUserInterfaceIdiomPad) {
            id parent = [self parentViewController];
            id grand = [parent parentViewController];
            Class containerCls = objc_getClass("CCUIContentModuleContainerViewController");
            if (grand && containerCls && [grand isKindOfClass:containerCls]) {
                CCContentModuleContainerVC *container = (CCContentModuleContainerVC *)grand;
                if (![container isExpanded] && [container respondsToSelector:@selector(expandModule)]) {
                    [container expandModule];
                }
            }
        }
    } @catch (NSException *e) {
        plcc_log("buttonTapped exception: %s", [[e description] UTF8String]);
    }
    if (orig_buttonTapped) orig_buttonTapped(self, _cmd, sender);
}

// ---------------------------------------------------------------------------
// Hook 安装（主线程执行，幂等）
// ---------------------------------------------------------------------------
static void plcc_install_all(void) {
    plcc_refresh_prefs();

    Class mgr = objc_getClass("CCUIModuleSettingsManager");
    if (mgr && !gHookedSettingsMgr) {
        SEL sel = sel_registerName("moduleSettingsForModuleIdentifier:prototypeSize:");
        if (class_getInstanceMethod(mgr, sel)) {
            gHookedSettingsMgr = YES;
            MSHookMessageEx(mgr, sel, (IMP)plcc_moduleSettings, (IMP *)&orig_moduleSettings);
            plcc_log("hooked CCUIModuleSettingsManager");
        }
    }

    Class vc = objc_getClass("CCUIConnectivityModuleViewController");
    if (vc && !gHookedConnVC) {
        SEL sel = sel_registerName("viewWillLayoutSubviews");
        if (class_getInstanceMethod(vc, sel)) {
            gHookedConnVC = YES;
            MSHookMessageEx(vc, sel, (IMP)plcc_viewWillLayoutSubviews, (IMP *)&orig_viewWillLayout);

            SEL sc = sel_registerName("numOfColsCompressed");
            if (!class_addMethod(vc, sc, (IMP)plcc_numOfCols, "q@:")) {
                Method mc = class_getInstanceMethod(vc, sc);
                if (mc) method_setImplementation(mc, (IMP)plcc_numOfCols);
            }
            SEL sr = sel_registerName("numOfRowsCompressed");
            if (!class_addMethod(vc, sr, (IMP)plcc_numOfRows, "q@:")) {
                Method mr = class_getInstanceMethod(vc, sr);
                if (mr) method_setImplementation(mr, (IMP)plcc_numOfRows);
            }
            plcc_log("hooked CCUIConnectivityModuleViewController");
        }
    }

    Class air = objc_getClass("CCUIConnectivityAirDropViewController");
    if (air && !gHookedAirDrop) {
        SEL sel = sel_registerName("buttonTapped:");
        if (class_getInstanceMethod(air, sel)) {
            gHookedAirDrop = YES;
            MSHookMessageEx(air, sel, (IMP)plcc_buttonTapped, (IMP *)&orig_buttonTapped);
            plcc_log("hooked CCUIConnectivityAirDropViewController");
        }
    }
}

static void plcc_dispatch_install(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        plcc_install_all();
    });
}

// ---------------------------------------------------------------------------
// 观察者
// ---------------------------------------------------------------------------
@interface PLCCObserver : NSObject
- (void)onBundleLoad:(NSNotification *)note;
- (void)onReload:(NSNotification *)note;
@end

@implementation PLCCObserver
- (void)onBundleLoad:(NSNotification *)note {
    (void)note;
    plcc_dispatch_install();
}
- (void)onReload:(NSNotification *)note {
    (void)note;
    plcc_dispatch_install();
}
@end

static PLCCObserver *gObserver = nil;

static void plcc_darwin_callback(CFNotificationCenterRef center, void *observer,
                                 CFStringRef name, const void *object,
                                 CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    plcc_dispatch_install();
}

// ---------------------------------------------------------------------------
// 入口
// ---------------------------------------------------------------------------
__attribute__((constructor)) static void plcc_ctor(void) {
    @autoreleasepool {
        plcc_refresh_prefs();
        plcc_log("ctor: loaded, enabled=%d mode=%ld", (int)gEnabled, gMode);

        plcc_install_all();

        gObserver = [[PLCCObserver alloc] init];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:gObserver
               selector:@selector(onBundleLoad:)
                   name:NSBundleDidLoadNotification
                 object:nil];
        [nc addObserver:gObserver
               selector:@selector(onReload:)
                   name:@"com.misakaproject.plampyCC/ReloadPrefs"
                 object:nil];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        plcc_darwin_callback,
                                        CFSTR(PLCC_RELOAD_NAME),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ plcc_install_all(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ plcc_install_all(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ plcc_install_all(); });

        plcc_log("ctor: observers registered");
    }
}
