/**
 * PlampyCCExtras
 *
 * Adds two missing behaviours to the PlampyCC plugin (without touching the
 * original PlampyCC.dylib, so its icon-beautification keeps working):
 *
 *  1. 定位 (CCLocation) 图标替换
 *     PlampyCC 自带的模块->图标映射表是硬编码的，里面没有定位模块，
 *     所以仅放入 Location.png 资源不会生效。这里 hook 按钮模块的布局，
 *     检测到定位模块时把图标替换为插件自带的 Location.png。
 *
 *  2. 链接模块(ConnectivityModule) 1*4 布局
 *     与 控制中心美化(CCBeautyAll) 的 "链接模块布局设置 1*4" 效果一致：
 *     hook CCUIModuleSettingsManager 的 moduleLayoutSizeForOrientation:，
 *     对连接模块返回 1 行 x 4 列的布局尺寸。
 *
 * 偏好设置写在 com.misakaproject.plampyCC（与 PlampyCC 同一域），
 * 键名以 kCce 开头，与原插件键互不冲突。
 */

#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

#define PREF_DOMAIN @"com.misakaproject.plampyCC"

static BOOL cce_enabled(void) {
    CFBooleanRef v = CFPreferencesCopyAppValue(CFSTR("kCceEnabled"), CFSTR(PREF_DOMAIN));
    BOOL en = (v == kCFBooleanTrue);
    if (v) CFRelease(v);
    return en;
}

static BOOL cce_layout_enabled(void) {
    CFBooleanRef v = CFPreferencesCopyAppValue(CFSTR("kCceConnectivityLayoutEnabled"), CFSTR(PREF_DOMAIN));
    BOOL en = (v == kCFBooleanTrue);
    if (v) CFRelease(v);
    return en;
}

static NSString *cce_layout_mode(void) {
    CFStringRef v = CFPreferencesCopyAppValue(CFSTR("kCceConnectivityLayoutMode"), CFSTR(PREF_DOMAIN));
    NSString *s = nil;
    if (v) {
        s = [(__bridge NSString *)v copy];
        CFRelease(v);
    }
    return s ?: @"1x4";
}

/** 从对象身上尽量取到模块标识符（不同 iOS 版本字段名不同） */
static NSString *cce_module_identifier(NSObject *obj) {
    if (!obj) return nil;
    NSArray *keys = @[@"moduleIdentifier", @"identifier", @"bundleIdentifier", @"moduleName"];
    for (NSString *k in keys) {
        @try {
            id v = [obj valueForKey:k];
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                return (NSString *)v;
        } @catch (...) {}
    }
    @try {
        id m = [obj valueForKey:@"module"];
        if (m) {
            id v = [m valueForKey:@"bundleIdentifier"];
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
            v = [m valueForKey:@"identifier"];
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
        }
    } @catch (...) {}
    return nil;
}

static BOOL cce_is_location_module(NSObject *obj) {
    NSString *mid = cce_module_identifier(obj);
    if (!mid) return NO;
    return [mid.lowercaseString containsString:@"location"];
}

static BOOL cce_is_connectivity_module(NSObject *obj) {
    NSString *mid = cce_module_identifier(obj);
    if (!mid) return NO;
    return [mid.lowercaseString containsString:@"connectivity"];
}

static UIImage *cce_location_image(void) {
    static UIImage *img = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray *paths = @[
            @"/var/jb/Library/Application Support/PlampyCC/Plampy/Icon/Location.png",
            @"/var/jb/Library/Application Support/PlampyCC/Pulsar/Icon/Location.png",
            @"/var/mobile/Library/Application Support/PlampyCC/Plampy/Icon/Location.png",
            @"/var/mobile/Library/Application Support/PlampyCC/Pulsar/Icon/Location.png",
        ];
        for (NSString *p in paths) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) {
                img = [UIImage imageWithContentsOfFile:p];
                break;
            }
        }
    });
    return img;
}

/** 递归替换视图树里的图标 */
static void cce_replace_icons(UIView *view, UIImage *img) {
    if (!view) return;
    @try {
        if ([view isKindOfClass:[UIImageView class]]) {
            ((UIImageView *)view).image = img;
        }
        if ([view isKindOfClass:[UIButton class]]) {
            [((UIButton *)view) setImage:img forState:UIControlStateNormal];
            [((UIButton *)view) setImage:img forState:UIControlStateSelected];
        }
    } @catch (...) {}
    for (UIView *sub in view.subviews) {
        cce_replace_icons(sub, img);
    }
}

#pragma mark - 1. 定位图标替换

%hook CCUIButtonModuleView

- (void)layoutSubviews {
    %orig;
    if (!cce_enabled()) return;
    if (!cce_is_location_module(self)) return;
    UIImage *img = cce_location_image();
    if (img) cce_replace_icons(self, img);
}

%end

%hook CCUIRoundButton

- (void)layoutSubviews {
    %orig;
    if (!cce_enabled()) return;
    if (!cce_is_location_module(self)) return;
    UIImage *img = cce_location_image();
    if (img) cce_replace_icons(self, img);
}

%end

#pragma mark - 2. 链接模块 1*4 布局

%hook CCUIModuleSettingsManager

- (CGSize)moduleLayoutSizeForOrientation:(long long)orientation {
    CGSize size = %orig;
    if (!cce_enabled() || !cce_layout_enabled()) return size;
    if (!cce_is_connectivity_module(self)) return size;

    NSString *mode = cce_layout_mode();
    // "1x4" = 1 行 4 列 -> width=列数=4, height=行数=1
    NSArray *parts = [mode componentsSeparatedByString:@"x"];
    if (parts.count == 2) {
        CGFloat rows = [parts[0] doubleValue];
        CGFloat cols = [parts[1] doubleValue];
        if (rows > 0 && cols > 0) {
            return CGSizeMake(cols, rows);
        }
    }
    return CGSizeMake(4, 1);
}

%end
