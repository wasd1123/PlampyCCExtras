/**
 * PlampyCCExtras 1.0.12 — 完整移植 CCBeautyAll 5.2.0-14 的「链接模块布局 1x4」。
 *
 * 逆向 kongzhimeihua.dylib（CCBeautyAll 真正实现 1x4 的 dylib，thin arm64）得到：
 *  0x209f0 初始化：仅 SpringBoard 进程执行；加载偏好到全局；
 *      MSHookMessageEx(CCUIModuleSettingsManager,
 *          moduleSettingsForModuleIdentifier:prototypeSize:, ...)
 *      CFNotificationCenterAddObserver(localCenter, ..., NSBundleDidLoadNotification, ..., 2)
 *  0x20eb8 通知回调：从 userInfo["NSLoadedClasses"] 判断
 *      CCUIConnectivityModuleViewController 已加载后：
 *      MSHookMessageEx(CCUIConnectivityModuleViewController, viewWillLayoutSubviews, ...)
 *      class_addMethod(CCUIConnectivityModuleViewController, numOfColsCompressed, "q@:")
 *      class_addMethod(CCUIConnectivityModuleViewController, numOfRowsCompressed, "q@:")
 *
 * 关键差异（1.0.10 及之前失败的原因）：
 *  - numOfColsCompressed / numOfRowsCompressed 在 iOS 原生类中【不存在】，
 *    CCBeautyAll 是用 class_addMethod 动态「新增」的，旧代码用 class_getInstanceMethod
 *    检查后直接放弃，导致两套布局 hook 从未安装。
 *  - 视图重排依赖 -[CCUIConnectivityModuleViewController viewWillLayoutSubviews]，
 *    按 portraitButtonViewControllers / landscapeButtonViewControllers 重新 setFrame:。
 *  - 偏好值 ccbConnectivityLayoutMode 是 NSNumber 0(2x3) / 1(1x4)，不是字符串。
 *  - 布局 dylib 必须采用 thin arm64e (cpusubtype 0x80000002)，与 kongzhimeihua.dylib
 *    完全一致；arm64e SpringBoard 不加载 arm64 dylib，否则 %ctor 根本不会执行。
 *
 * 偏好域：com.misakaproject.plampyCC
 *   kLinkModuleLayoutEnabled (Bool)    链接模块布局设置开关
 *   kLinkModuleLayoutMode    (Number)  0 = 2x3, 1 = 1x4
 * 兼容字符串 "2x3"/"1x4"、旧键 kCceConnectivityLayout*、
 * 以及 CCBeautyAll 原域 com.binglan.binglankzmh 的同名键。
 */

#import <substrate.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <stdarg.h>

#define PLAMPY_DOMAIN CFSTR("com.misakaproject.plampyCC")
#define CCB_DOMAIN    CFSTR("com.binglan.binglankzmh")
#define CONNECTIVITY_MODULE_ID @"com.apple.control-center.ConnectivityModule"
#define kPrefsChanged "com.misakaproject.plampyCC/ReloadPrefs"

static int g_log_count = 0;

/** 多路径诊断日志 + 写入偏好域 cce_diag，确保任意越狱根路径都能看到注入证据 */
static void cce_log(NSString *fmt, ...) {
    if (g_log_count >= 80) return;
    g_log_count++;

    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg];

    static const char *paths[] = {
        "/var/mobile/Library/Preferences/plampycc_extras.log",
        "/var/jb/var/mobile/Library/Preferences/plampycc_extras.log",
        "/private/var/mobile/Library/Preferences/plampycc_extras.log",
        "/tmp/plampycc_extras.log",
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *fp = fopen(paths[i], "a");
        if (fp) {
            fputs(line.UTF8String, fp);
            fclose(fp);
        }
    }
    CFPreferencesSetAppValue(CFSTR("cce_diag"), (__bridge CFStringRef)line, PLAMPY_DOMAIN);
    CFPreferencesAppSynchronize(PLAMPY_DOMAIN);
}

static NSDictionary *cce_plist_file(NSString *domain) {
    static NSArray *bases = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        bases = @[
            @"/var/mobile/Library/Preferences/",
            @"/var/jb/var/mobile/Library/Preferences/",
            @"/private/var/mobile/Library/Preferences/",
        ];
    });
    for (NSString *base in bases) {
        NSString *path = [[base stringByAppendingString:domain] stringByAppendingString:@".plist"];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) return d;
    }
    return nil;
}

static id cce_pref_value(NSString *domain, NSString *key) {
    CFStringRef cfDomain = CFStringCreateWithCString(NULL, domain.UTF8String, kCFStringEncodingUTF8);
    if (cfDomain) {
        CFPreferencesAppSynchronize(cfDomain);
        CFPropertyListRef raw = CFPreferencesCopyAppValue((__bridge CFStringRef)key, cfDomain);
        id value = raw ? CFBridgingRelease(raw) : nil;
        CFRelease(cfDomain);
        if (value) return value;
    }
    return cce_plist_file(domain)[key];
}

static NSInteger cce_mode_from_value(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v integerValue];
    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)v lowercaseString];
        if ([s isEqualToString:@"1x4"] || [s isEqualToString:@"4x1"] || [s isEqualToString:@"1"]) return 1;
        if ([s isEqualToString:@"2x3"] || [s isEqualToString:@"3x2"] || [s isEqualToString:@"0"]) return 0;
        return [s integerValue];
    }
    return -1;
}

static BOOL cce_first_bool(NSString *key1, NSString *key2, NSString *ccbKey) {
    id v = cce_pref_value(@"com.misakaproject.plampyCC", key1);
    if (!v && key2) v = cce_pref_value(@"com.misakaproject.plampyCC", key2);
    if (!v && ccbKey) v = cce_pref_value(@"com.binglan.binglankzmh", ccbKey);
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v boolValue];
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v boolValue];
    return NO;
}

static NSInteger cce_layout_mode(void) {
    id v = cce_pref_value(@"com.misakaproject.plampyCC", @"kLinkModuleLayoutMode");
    if (!v) v = cce_pref_value(@"com.misakaproject.plampyCC", @"kCceConnectivityLayoutMode");
    if (!v) v = cce_pref_value(@"com.binglan.binglankzmh", @"ccbConnectivityLayoutMode");
    NSInteger m = cce_mode_from_value(v);
    return (m < 0) ? 1 : m;   // CCBeautyAll 未设置时默认为 1 (1x4)
}

static int g_initialized = 0;
static int g_enabled = 0;
static NSInteger g_mode = 1;

static void cce_reload_prefs(void) {
    g_initialized = 1;
    g_enabled = cce_first_bool(@"kLinkModuleLayoutEnabled",
                               @"kCceConnectivityLayoutEnabled",
                               @"ccbConnectivityLayoutEnabled") ? 1 : 0;
    g_mode = cce_layout_mode();
}

static void cce_prefs_changed(CFNotificationCenterRef center, void *observer,
                              CFStringRef name, const void *object,
                              CFDictionaryRef userInfo) {
    cce_log(@"prefs changed notification: %@", name ? (__bridge id)name : @"<nil>");
    cce_reload_prefs();
}

#pragma mark - Hook 1: CCUIModuleSettingsManager

@protocol CCUIModuleSettingsInit <NSObject>
- (id)initWithPortraitLayoutSize:(CGSize)portraitSize landscapeLayoutSize:(CGSize)landscapeSize;
@end

static id (*orig_moduleSettingsForModuleIdentifier)(id, SEL, id, CGSize);

static id cce_moduleSettingsForModuleIdentifier(id self, SEL _cmd, id moduleIdentifier, CGSize prototypeSize) {
    cce_reload_prefs();
    if (g_initialized == 1 && g_enabled == 1 &&
        [moduleIdentifier isKindOfClass:[NSString class]] &&
        [(NSString *)moduleIdentifier isEqualToString:CONNECTIVITY_MODULE_ID]) {
        // 与 kongzhimeihua.dylib 0x20e10 完全一致：mode==0 -> (2,3)，否则 -> (4,1)
        CGSize layoutSize = (g_mode == 0) ? CGSizeMake(2, 3) : CGSizeMake(4, 1);
        Class settingsClass = objc_getClass("CCUIModuleSettings");
        if (settingsClass) {
            id<CCUIModuleSettingsInit> instance = (id<CCUIModuleSettingsInit>)[settingsClass alloc];
            id settings = [instance initWithPortraitLayoutSize:layoutSize landscapeLayoutSize:layoutSize];
            if (settings) {
                cce_log(@"moduleSettings: ConnectivityModule -> (%.0f, %.0f) mode=%ld",
                        layoutSize.width, layoutSize.height, (long)g_mode);
                return settings;
            }
        }
    }
    return orig_moduleSettingsForModuleIdentifier
        ? orig_moduleSettingsForModuleIdentifier(self, _cmd, moduleIdentifier, prototypeSize) : nil;
}

#pragma mark - Hook 2/3/4: CCUIConnectivityModuleViewController

static NSInteger cce_numOfColsCompressed(id self, SEL _cmd) {
    cce_reload_prefs();
    NSInteger ret = (g_initialized == 1 && g_enabled == 1 && g_mode != 0) ? 5 : 2;
    cce_log(@"numOfColsCompressed -> %ld (enabled=%d mode=%ld)", (long)ret, g_enabled, (long)g_mode);
    return ret;
}

static NSInteger cce_numOfRowsCompressed(id self, SEL _cmd) {
    cce_reload_prefs();
    NSInteger ret = (g_initialized == 1 && g_enabled == 1 && g_mode != 0) ? 1 : 3;
    cce_log(@"numOfRowsCompressed -> %ld (enabled=%d mode=%ld)", (long)ret, g_enabled, (long)g_mode);
    return ret;
}

@protocol CCUIConnectivityVC <NSObject>
- (BOOL)isExpanded;
- (BOOL)_isPortrait;
- (NSArray *)portraitButtonViewControllers;
- (NSArray *)landscapeButtonViewControllers;
- (CGSize)_compressedButtonSize;
- (UIView *)view;
- (NSInteger)numOfColsCompressed;
- (NSInteger)numOfRowsCompressed;
@end

static void (*orig_viewWillLayoutSubviews)(id, SEL);

static void cce_viewWillLayoutSubviews(id self, SEL _cmd) {
    if (orig_viewWillLayoutSubviews) orig_viewWillLayoutSubviews(self, _cmd);

    cce_reload_prefs();
    if (!(g_initialized == 1 && g_enabled == 1 && g_mode != 0)) return;

    id<CCUIConnectivityVC> vc = (id<CCUIConnectivityVC>)self;
    if (![vc respondsToSelector:@selector(isExpanded)] || ![vc isExpanded]) return;
    if (![vc respondsToSelector:@selector(_isPortrait)] ||
        ![vc respondsToSelector:@selector(portraitButtonViewControllers)] ||
        ![vc respondsToSelector:@selector(landscapeButtonViewControllers)] ||
        ![vc respondsToSelector:@selector(_compressedButtonSize)] ||
        ![vc respondsToSelector:@selector(view)]) return;

    NSArray *buttonVCs = [vc _isPortrait] ? [vc portraitButtonViewControllers] : [vc landscapeButtonViewControllers];
    if (![buttonVCs isKindOfClass:[NSArray class]] || buttonVCs.count == 0) return;

    NSInteger cols = [vc numOfColsCompressed];
    cols = MIN(cols, (NSInteger)buttonVCs.count);
    NSInteger rows = [vc numOfRowsCompressed];
    if (cols < 1 || rows < 1) return;

    CGSize btnSize = [vc _compressedButtonSize];
    UIView *container = [vc view];
    CGSize boundsSize = container.bounds.size;
    CGFloat gapX = (btnSize.width * (CGFloat)cols - boundsSize.width) / (CGFloat)(cols + 1);
    CGFloat gapY = (btnSize.height * (CGFloat)rows - boundsSize.height) / (CGFloat)(rows + 1);
    NSInteger total = MIN(cols * rows, (NSInteger)buttonVCs.count);

    for (NSInteger idx = 0; idx < total; idx++) {
        NSInteger row = idx / cols;
        NSInteger col = idx % cols;
        id bvc = buttonVCs[idx];
        UIView *bv = [bvc isKindOfClass:[UIView class]] ? (UIView *)bvc :
            ([bvc respondsToSelector:@selector(view)] ? [bvc performSelector:@selector(view)] : nil);
        if (![bv isKindOfClass:[UIView class]]) continue;
        bv.alpha = 1.0;
        bv.frame = CGRectMake(gapX * (CGFloat)(col + 1) + btnSize.width * (CGFloat)col,
                              gapY * (CGFloat)(row + 1) + btnSize.height * (CGFloat)row,
                              btnSize.width, btnSize.height);
    }
    cce_log(@"viewWillLayoutSubviews: %ld buttons in %ld x %ld grid", (long)total, (long)cols, (long)rows);
}

#pragma mark - Deferred hook installation

static BOOL cce_install_manager_hook(void) {
    static BOOL done = NO;
    if (done) return YES;
    Class cls = objc_getClass("CCUIModuleSettingsManager");
    if (!cls) return NO;
    done = YES;
    MSHookMessageEx(cls,
                    @selector(moduleSettingsForModuleIdentifier:prototypeSize:),
                    (IMP)cce_moduleSettingsForModuleIdentifier,
                    (IMP *)&orig_moduleSettingsForModuleIdentifier);
    cce_log(@"installed CCUIModuleSettingsManager hook");
    return YES;
}

static BOOL cce_install_connectivity_hooks(void) {
    static BOOL done = NO;
    if (done) return YES;
    Class cls = objc_getClass("CCUIConnectivityModuleViewController");
    if (!cls) return NO;
    done = YES;

    MSHookMessageEx(cls, @selector(viewWillLayoutSubviews),
                    (IMP)cce_viewWillLayoutSubviews,
                    (IMP *)&orig_viewWillLayoutSubviews);

    // 关键：这两个方法 iOS 原生并不存在，必须 class_addMethod 动态新增
    if (!class_addMethod(cls, @selector(numOfColsCompressed), (IMP)cce_numOfColsCompressed, "q@:")) {
        MSHookMessageEx(cls, @selector(numOfColsCompressed),
                        (IMP)cce_numOfColsCompressed, NULL);
    }
    if (!class_addMethod(cls, @selector(numOfRowsCompressed), (IMP)cce_numOfRowsCompressed, "q@:")) {
        MSHookMessageEx(cls, @selector(numOfRowsCompressed),
                        (IMP)cce_numOfRowsCompressed, NULL);
    }
    cce_log(@"installed CCUIConnectivityModuleViewController hooks (viewWillLayoutSubviews + synthetic cols/rows)");
    return YES;
}

static void cce_bundle_loaded_cb(CFNotificationCenterRef center, void *observer,
                                 CFStringRef name, const void *object,
                                 CFDictionaryRef userInfo) {
    if (!userInfo) return;
    id loaded = (__bridge id)CFDictionaryGetValue(userInfo, CFSTR("NSLoadedClasses"));
    if (![loaded isKindOfClass:[NSArray class]]) return;
    NSArray *classes = (NSArray *)loaded;
    Class conn = objc_getClass("CCUIConnectivityModuleViewController");
    Class airdrop = objc_getClass("CCUIConnectivityAirDropViewController");
    if (conn && [classes containsObject:(id)conn] &&
        (!airdrop || [classes containsObject:(id)airdrop])) {
        cce_log(@"NSBundleDidLoadNotification: Connectivity classes present");
        cce_install_connectivity_hooks();
    }
}

%ctor {
    @autoreleasepool {
        const char *proc = getprogname();
        cce_log(@"=== PlampyCCExtras 1.0.12 loaded, proc=%s ===", proc ? proc : "?");
        cce_reload_prefs();

        CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(darwin, NULL, cce_prefs_changed,
                                        CFSTR(kPrefsChanged), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, cce_prefs_changed,
                                        CFSTR("com.binglan.binglankzmh.prefsChanged"), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        if (!proc || strcmp(proc, "SpringBoard") != 0) return;

        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), NULL,
                                        cce_bundle_loaded_cb,
                                        CFSTR("NSBundleDidLoadNotification"), NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            cce_bundle_loaded_cb(NULL, NULL, (__bridge CFStringRef)note.name, NULL,
                                 (__bridge CFDictionaryRef)note.userInfo);
        }];

        cce_install_manager_hook();
        cce_install_connectivity_hooks();

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            cce_install_manager_hook(); cce_install_connectivity_hooks(); cce_reload_prefs();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            cce_install_manager_hook(); cce_install_connectivity_hooks(); cce_reload_prefs();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            cce_install_manager_hook(); cce_install_connectivity_hooks(); cce_reload_prefs();
        });
    }
}
