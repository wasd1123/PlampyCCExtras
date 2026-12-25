/**
 * PlampyCCExtras — 将 控制中心美化 (CCBeautyAll 5.2.0-14) 的
 * 「链接模块布局设置 1x4」效果移植到 PlampyCC。
 *
 * 逆向自 com.wasd1123.ccbeautyall_5.2.0-14_iphoneos-arm64.deb 中
 * kongzhimeihua.dylib 的真实实现：
 *
 *  1. -[CCUIModuleSettingsManager moduleSettingsForModuleIdentifier:prototypeSize:]
 *     当 moduleIdentifier == "com.apple.control-center.ConnectivityModule"
 *     且布局开关打开时，返回 [[CCUIModuleSettings alloc]
 *         initWithPortraitLayoutSize:CGSizeMake(4,1)
 *         landscapeLayoutSize:CGSizeMake(4,1)]；未设置模式时为 CGSizeMake(2,3)。
 *
 *  2. -[CCUIConnectivityModuleViewController numOfColsCompressed]
 *     返回 [modeString integerValue]（"1x4" -> 1，"2x3" -> 2），默认 2。
 *
 *  3. -[CCUIConnectivityModuleViewController numOfRowsCompressed]
 *     mode 非 0 时返回 1，默认 3。
 *
 * 偏好域：com.misakaproject.plampyCC（与 PlampyCC / PlampyCC.bundle 一致）
 *   kLinkModuleLayoutEnabled (Bool)    链接模块布局设置开关
 *   kLinkModuleLayoutMode    (String)  "2x3" / "1x4"
 * 同时兼容旧键 kCceConnectivityLayoutEnabled / kCceConnectivityLayoutMode，
 * 以及 CCBeautyAll 原域 com.binglan.binglankzmh 的
 *   ccbConnectivityLayoutEnabled / ccbConnectivityLayoutMode。
 */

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

static BOOL cce_bool_in_domain(CFStringRef domain, CFStringRef key) {
    if (!domain || !key) return NO;
    CFPreferencesAppSynchronize(domain);
    CFPropertyListRef raw = CFPreferencesCopyAppValue(key, domain);
    BOOL value = (raw == kCFBooleanTrue);
    if (raw) CFRelease(raw);
    return value;
}

static NSString *cce_string_in_domain(CFStringRef domain, CFStringRef key) {
    if (!domain || !key) return nil;
    CFPreferencesAppSynchronize(domain);
    CFPropertyListRef raw = CFPreferencesCopyAppValue(key, domain);
    NSString *result = nil;
    if (raw && CFGetTypeID(raw) == CFStringGetTypeID()) {
        result = [(__bridge NSString *)raw copy];
    }
    if (raw) CFRelease(raw);
    return result;
}

static BOOL cce_first_bool(CFStringRef domain, CFStringRef key1, CFStringRef key2, CFStringRef key3) {
    if (cce_bool_in_domain(domain, key1)) return YES;
    if (key2 && cce_bool_in_domain(domain, key2)) return YES;
    if (key3 && cce_bool_in_domain(CCB_DOMAIN, key3)) return YES;
    return NO;
}

static NSString *cce_first_string(CFStringRef domain, CFStringRef key1, CFStringRef key2, CFStringRef key3) {
    NSString *s = cce_string_in_domain(domain, key1);
    if (s.length > 0) return s;
    if (key2) {
        s = cce_string_in_domain(domain, key2);
        if (s.length > 0) return s;
    }
    if (key3) {
        s = cce_string_in_domain(CCB_DOMAIN, key3);
        if (s.length > 0) return s;
    }
    return nil;
}

static BOOL cce_layout_enabled(void) {
    return cce_first_bool(
        PLAMPY_DOMAIN,
        CFSTR("kLinkModuleLayoutEnabled"),
        CFSTR("kCceConnectivityLayoutEnabled"),
        CFSTR("ccbConnectivityLayoutEnabled")
    );
}

/** 与 CCBeautyAll 一致：直接取 [modeString integerValue]（"1x4" -> 1，"2x3" -> 2，未设置 -> 0） */
static NSInteger cce_layout_mode(void) {
    NSString *mode = cce_first_string(
        PLAMPY_DOMAIN,
        CFSTR("kLinkModuleLayoutMode"),
        CFSTR("kCceConnectivityLayoutMode"),
        CFSTR("ccbConnectivityLayoutMode")
    );
    return mode.length > 0 ? [mode integerValue] : 0;
}

static void cce_prefs_changed(CFNotificationCenterRef center, void *observer,
                              CFStringRef name, const void *object,
                              CFDictionaryRef userInfo) {
    CFPreferencesAppSynchronize(PLAMPY_DOMAIN);
    CFPreferencesAppSynchronize(CCB_DOMAIN);
}

%ctor {
    @autoreleasepool {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        cce_prefs_changed,
                                        CFSTR(PREFS_CHANGED_NOTIFICATION),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}

%hook CCUIModuleSettingsManager

- (id)moduleSettingsForModuleIdentifier:(id)moduleIdentifier prototypeSize:(CGSize)prototypeSize {
    if (!cce_layout_enabled()) return %orig;
    if (![moduleIdentifier isKindOfClass:[NSString class]]) return %orig;
    if (![(NSString *)moduleIdentifier isEqualToString:CONNECTIVITY_MODULE_ID]) return %orig;

    NSInteger mode = cce_layout_mode();
    // CCBeautyAll: 默认 2 列 x 3 行；开启布局（1x4）时为 4 列 x 1 行
    CGSize layoutSize = (mode == 0) ? CGSizeMake(2, 3) : CGSizeMake(4, 1);
    Class settingsClass = %c(CCUIModuleSettings);
    if (!settingsClass) return %orig;

    id<CCUIModuleSettingsInit> instance = (id<CCUIModuleSettingsInit>)[settingsClass alloc];
    id settings = [instance initWithPortraitLayoutSize:layoutSize
                                   landscapeLayoutSize:layoutSize];
    return settings ?: %orig;
}

%end

%hook CCUIConnectivityModuleViewController

- (NSInteger)numOfColsCompressed {
    if (!cce_layout_enabled()) return %orig;
    NSInteger mode = cce_layout_mode();
    return (mode == 0) ? 2 : mode;
}

- (NSInteger)numOfRowsCompressed {
    if (!cce_layout_enabled()) return %orig;
    NSInteger mode = cce_layout_mode();
    return (mode == 0) ? 3 : 1;
}

%end
