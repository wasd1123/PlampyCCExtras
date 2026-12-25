/**
 * PlampyCCExtras
 *
 * 并入 PlampyCC 插件包的运行时 hook（原 PlampyCC.dylib 不动）：
 *
 *  1. 定位 (CCLocation) 图标替换
 *  2. 链接模块(ConnectivityModule) 1*4 布局
 *
 * 偏好写在 com.misakaproject.plampyCC（与 PlampyCC 同一域），
 * 键名以 kCce 开头。
 */

#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

#define PREF_DOMAIN "com.misakaproject.plampyCC"

static void cce_sync(void) {
    CFPreferencesAppSynchronize(CFSTR(PREF_DOMAIN));
}

static BOOL cce_bool(NSString *key) {
    cce_sync();
    CFBooleanRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR(PREF_DOMAIN));
    BOOL en = (v == kCFBooleanTrue);
    if (v) CFRelease(v);
    return en;
}

static BOOL cce_enabled(void) {
    return cce_bool(@"kCceEnabled");
}

static BOOL cce_layout_enabled(void) {
    return cce_bool(@"kCceConnectivityLayoutEnabled");
}

static NSString *cce_layout_mode(void) {
    cce_sync();
    CFStringRef v = CFPreferencesCopyAppValue(CFSTR("kCceConnectivityLayoutMode"), CFSTR(PREF_DOMAIN));
    NSString *s = nil;
    if (v) {
        s = [(__bridge NSString *)v copy];
        CFRelease(v);
    }
    return s ?: @"1x4";
}

/** 尽量取模块标识符：属性、KVC、ivar 多级兜底 */
static NSString *cce_module_identifier(id obj) {
    if (!obj) return nil;
    static NSArray *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @[@"moduleIdentifier", @"identifier", @"bundleIdentifier",
                 @"moduleName", @"module.bundleIdentifier", @"module.identifier",
                 @"module.moduleIdentifier"];
    });
    for (NSString *k in keys) {
        @try {
            id v = [obj valueForKey:k];
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                return (NSString *)v;
        } @catch (...) {}
    }
    @try {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList([obj class], &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *name = ivar_getName(ivars[i]);
            if (!name) continue;
            NSString *n = [NSString stringWithUTF8String:name];
            if ([n containsString:@"module"] || [n containsString:@"Module"]) {
                id v = object_getIvar(obj, ivars[i]);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                    return (NSString *)v;
                id id2 = [v valueForKey:@"identifier"];
                if ([id2 isKindOfClass:[NSString class]]) return (NSString *)id2;
                id2 = [v valueForKey:@"bundleIdentifier"];
                if ([id2 isKindOfClass:[NSString class]]) return (NSString *)id2;
            }
        }
        if (ivars) free(ivars);
    } @catch (...) {}
    return nil;
}

static BOOL cce_is_connectivity_module(id obj) {
    NSString *mid = cce_module_identifier(obj);
    if (!mid) {
        NSString *cls = NSStringFromClass([obj class]);
        return [cls.lowercaseString containsString:@"connectivity"];
    }
    return [mid.lowercaseString containsString:@"connectivity"];
}

static BOOL cce_is_location_module(id obj) {
    NSString *mid = cce_module_identifier(obj);
    if (!mid) return NO;
    return [mid.lowercaseString containsString:@"location"];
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

#pragma mark - 定位图标替换

%hook CCUIButtonModuleView

- (void)layoutSubviews {
    %orig;
    if (!cce_enabled()) return;
    if (!cce_is_location_module(self)) return;
    UIImage *img = cce_location_image();
    if (img) cce_replace_icons((UIView *)self, img);
}

%end

%hook CCUIRoundButton

- (void)layoutSubviews {
    %orig;
    if (!cce_enabled()) return;
    if (!cce_is_location_module(self)) return;
    UIImage *img = cce_location_image();
    if (img) cce_replace_icons((UIView *)self, img);
}

%end

#pragma mark - 链接模块 1*4 布局

%hook CCUIModuleSettingsManager

- (CGSize)moduleLayoutSizeForOrientation:(long long)orientation {
    CGSize size = %orig;
    if (!cce_layout_enabled()) return size;
    if (!cce_is_connectivity_module(self)) return size;

    NSString *mode = cce_layout_mode();
    NSArray *parts = [mode componentsSeparatedByString:@"x"];
    CGFloat rows = 1, cols = 4;
    if (parts.count == 2) {
        rows = [parts[0] doubleValue];
        cols = [parts[1] doubleValue];
    }
    if (rows <= 0) rows = 1;
    if (cols <= 0) cols = 4;
    return CGSizeMake(cols, rows);
}

%end
