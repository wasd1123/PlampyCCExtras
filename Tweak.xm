/**
 * PlampyCCExtras 1.0.10 — 将 控制中心美化 (CCBeautyAll 5.2.0-14) 的
 * 「链接模块布局设置 2x3 / 1x4」效果移植到 PlampyCC。
 *
 * 关键点（逆向 kongzhimeihua.dylib 得到）：
 *  - CCBeautyAll 并非在注入瞬间 %hook，而是监听 NSBundleDidLoadNotification
 *    (NSLoadedClasses) 等控制中心相关类真正加载后再 MSHookMessageEx，
 *    否则 CCUIModuleSettingsManager / CCUIConnectivityModuleViewController
 *    尚未加载，hook 会静默失败。本实现同样采用延迟 + 通知双保险安装。
 *  - -[CCUIModuleSettingsManager moduleSettingsForModuleIdentifier:prototypeSize:]
 *    当 moduleIdentifier == "com.apple.control-center.ConnectivityModule"
 *    且布局开关打开时，返回 [[CCUIModuleSettings alloc]
 *        initWithPortraitLayoutSize:size landscapeLayoutSize:size]，
 *    size = (mode == 0) ? CGSizeMake(2,3) : CGSizeMake(4,1)。
 *  - -[CCUIConnectivityModuleViewController numOfColsCompressed] 返回
 *    mode == 0 ? 2 : [modeString integerValue]（"1x4" -> 1，"2x3" -> 2）；
 *    numOfRowsCompressed 返回 mode == 0 ? 3 : 1。
 *
 * 偏好主域：com.misakaproject.plampyCC
 *   kLinkModuleLayoutEnabled (Bool)    链接模块布局设置开关
 *   kLinkModuleLayoutMode    (String)  "2x3" / "1x4"
 * 兼容旧键 kCceConnectivityLayoutEnabled / kCceConnectivityLayoutMode、
 * CCBeautyAll 原域 com.binglan.binglankzmh 的
 *   ccbConnectivityLayoutEnabled / ccbConnectivityLayoutMode、
 * 并直读 plist 文件兜底（rootless 下 cfprefsd 缓存差异）。
 */

#import <substrate.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

#define PLAMPY_DOMAIN CFSTR("com.misakaproject.plampyCC")
#define CCB_DOMAIN    CFSTR("com.binglan.binglankzmh")
#define CONNECTIVITY_MODULE_ID @"com.apple.control-center.ConnectivityModule"
#define PREFS_CHANGED_NOTIFICATION "com.misakaproject.plampyCC/ReloadPrefs"

@protocol CCUIModuleSettingsInit <NSObject>
- (id)initWithPortraitLayoutSize:(CGSize)portraitSize landscapeLayoutSize:(CGSize)landscapeSize;
@end

/** 诊断日志：写入 /var/mobile/Library/Preferences/plampycc_extras.log（失败则试 /var/jb 路径） */
static void cce_log(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg];
    static NSArray *paths = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        paths = @[
            @"/var/mobile/Library/Preferences/plampycc_extras.log",
            @"/var/jb/var/mobile/Library/Preferences/plampycc_extras.log",
        ];
    });
    for (NSString *path in paths) {
        FILE *fp = fopen(path.UTF8String, "a");
        if (fp) {
            fputs(line.UTF8String, fp);
            fclose(fp);
            break;
        }
    }
}

static NSDictionary *cce_plist_file(NSString *domain) {
    static NSArray *bases = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        bases = @[
            @"/var/jb/var/mobile/Library/Preferences/",
            @"/var/mobile/Library/Preferences/",
            @"/private/var/mobile/Library/Preferences/",
        ];
    });
    for (NSString *base in bases) {
        NSString *path = [base stringByAppendingString:domain];
        path = [path stringByAppendingString:@".plist"];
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
    NSDictionary *dict = cce_plist_file(domain);
    return dict[key];
}

static BOOL cce_first_bool(NSString *key1, NSString *key2, NSString *ccbKey) {
    id v = cce_pref_value(@"com.misakaproject.plampyCC", key1);
    if (!v && key2) v = cce_pref_value(@"com.misakaproject.plampyCC", key2);
    if (!v && ccbKey) v = cce_pref_value(@"com.binglan.binglankzmh", ccbKey);
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v boolValue];
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v boolValue];
    return NO;
}

static BOOL cce_layout_enabled(void) {
    return cce_first_bool(@"kLinkModuleLayoutEnabled",
                          @"kCceConnectivityLayoutEnabled",
                          @"ccbConnectivityLayoutEnabled");
}

/** 与 CCBeautyAll 一致：[modeString integerValue]（"1x4" -> 1，"2x3" -> 2，未设置 -> 0） */
static NSInteger cce_layout_mode(void) {
    id v = cce_pref_value(@"com.misakaproject.plampyCC", @"kLinkModuleLayoutMode");
    if (!v) v = cce_pref_value(@"com.misakaproject.plampyCC", @"kCceConnectivityLayoutMode");
    if (!v) v = cce_pref_value(@"com.binglan.binglankzmh", @"ccbConnectivityLayoutMode");
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v integerValue];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v integerValue];
    return 0;
}

static void cce_prefs_changed(CFNotificationCenterRef center, void *observer,
                              CFStringRef name, const void *object,
                              CFDictionaryRef userInfo) {
    CFPreferencesAppSynchronize(PLAMPY_DOMAIN);
    CFPreferencesAppSynchronize(CCB_DOMAIN);
}

#pragma mark - Hook implementations (manual MSHookMessageEx for deferred install)

static id (*orig_moduleSettingsForModuleIdentifier)(id, SEL, id, CGSize);

static id cce_moduleSettingsForModuleIdentifier(id self, SEL _cmd, id moduleIdentifier, CGSize prototypeSize) {
    static int logCount = 0;
    if (logCount < 40) {
        logCount++;
        cce_log(@"moduleSettingsForModuleIdentifier called: id=%@ enabled=%d mode=%ld", moduleIdentifier,
                (int)cce_layout_enabled(), (long)cce_layout_mode());
    }
    if (!cce_layout_enabled()) {
        return orig_moduleSettingsForModuleIdentifier(self, _cmd, moduleIdentifier, prototypeSize);
    }
    if (![moduleIdentifier isKindOfClass:[NSString class]] ||
        ![(NSString *)moduleIdentifier isEqualToString:CONNECTIVITY_MODULE_ID]) {
        return orig_moduleSettingsForModuleIdentifier(self, _cmd, moduleIdentifier, prototypeSize);
    }

    NSInteger mode = cce_layout_mode();
    // CCBeautyAll: 默认 2 列 x 3 行；开启布局（1x4）时为 4 列 x 1 行
    CGSize layoutSize = (mode == 0) ? CGSizeMake(2, 3) : CGSizeMake(4, 1);
    Class settingsClass = objc_getClass("CCUIModuleSettings");
    if (!settingsClass) {
        return orig_moduleSettingsForModuleIdentifier(self, _cmd, moduleIdentifier, prototypeSize);
    }

    id<CCUIModuleSettingsInit> instance = (id<CCUIModuleSettingsInit>)[settingsClass alloc];
    id settings = [instance initWithPortraitLayoutSize:layoutSize
                                   landscapeLayoutSize:layoutSize];
    return settings ?: orig_moduleSettingsForModuleIdentifier(self, _cmd, moduleIdentifier, prototypeSize);
}

static NSInteger (*orig_numOfColsCompressed)(id, SEL);

static NSInteger cce_numOfColsCompressed(id self, SEL _cmd) {
    static int logCount = 0;
    if (logCount < 40) {
        logCount++;
        cce_log(@"numOfColsCompressed called: enabled=%d mode=%ld", (int)cce_layout_enabled(), (long)cce_layout_mode());
    }
    if (!cce_layout_enabled()) return orig_numOfColsCompressed(self, _cmd);
    NSInteger mode = cce_layout_mode();
    return (mode == 0) ? 2 : mode;
}

static NSInteger (*orig_numOfRowsCompressed)(id, SEL);

static NSInteger cce_numOfRowsCompressed(id self, SEL _cmd) {
    static int logCount = 0;
    if (logCount < 40) {
        logCount++;
        cce_log(@"numOfRowsCompressed called: enabled=%d mode=%ld", (int)cce_layout_enabled(), (long)cce_layout_mode());
    }
    if (!cce_layout_enabled()) return orig_numOfRowsCompressed(self, _cmd);
    NSInteger mode = cce_layout_mode();
    return (mode == 0) ? 3 : 1;
}

static void cce_install_hooks(void) {
    static BOOL managerHooked = NO;
    static BOOL vcHooked = NO;
    if (!managerHooked) {
        Class manager = objc_getClass("CCUIModuleSettingsManager");
        Method m = manager ? class_getInstanceMethod(manager, @selector(moduleSettingsForModuleIdentifier:prototypeSize:)) : NULL;
        cce_log(@"install: manager class=%p method=%p hooked=%d", manager, m, (int)managerHooked);
        if (manager && m) {
            MSHookMessageEx(manager,
                            @selector(moduleSettingsForModuleIdentifier:prototypeSize:),
                            (IMP)cce_moduleSettingsForModuleIdentifier,
                            (IMP *)&orig_moduleSettingsForModuleIdentifier);
            managerHooked = YES;
            cce_log(@"install: manager hooked OK");
        }
    }
    if (!vcHooked) {
        Class vc = objc_getClass("CCUIConnectivityModuleViewController");
        Method mc = vc ? class_getInstanceMethod(vc, @selector(numOfColsCompressed)) : NULL;
        Method mr = vc ? class_getInstanceMethod(vc, @selector(numOfRowsCompressed)) : NULL;
        cce_log(@"install: vc class=%p colMethod=%p rowMethod=%p hooked=%d", vc, mc, mr, (int)vcHooked);
        if (vc && mc && mr) {
            MSHookMessageEx(vc, @selector(numOfColsCompressed),
                            (IMP)cce_numOfColsCompressed, (IMP *)&orig_numOfColsCompressed);
            MSHookMessageEx(vc, @selector(numOfRowsCompressed),
                            (IMP)cce_numOfRowsCompressed, (IMP *)&orig_numOfRowsCompressed);
            vcHooked = YES;
            cce_log(@"install: vc hooked OK");
        }
    }
}

%ctor {
    @autoreleasepool {
        cce_log(@"=== PlampyCCExtras 1.0.10 loaded ===");
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        cce_prefs_changed,
                                        CFSTR(PREFS_CHANGED_NOTIFICATION),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        // 控制中心相关类通常晚于 SpringBoard 注入加载，监听 bundle 加载并多次兜底
        [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            cce_install_hooks();
        }];

        cce_install_hooks();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ cce_install_hooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ cce_install_hooks(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ cce_install_hooks(); });
    }
}
