/**
 * PlampyCCExtras
 *
 * Adds two missing behaviours to the PlampyCC plugin (without touching the
 * original PlampyCC.dylib, so its icon-beautification keeps working):
 *
 *  1. 瀹氫綅 (CCLocation) 鍥炬爣鏇挎崲
 *     PlampyCC 鑷甫鐨勬ā鍧?>鍥炬爣鏄犲皠琛ㄦ槸纭紪鐮佺殑锛岄噷闈㈡病鏈夊畾浣嶆ā鍧楋紝
 *     鎵€浠ヤ粎鏀惧叆 Location.png 璧勬簮涓嶄細鐢熸晥銆傝繖閲?hook 鎸夐挳妯″潡鐨勫竷灞€锛? *     妫€娴嬪埌瀹氫綅妯″潡鏃舵妸鍥炬爣鏇挎崲涓烘彃浠惰嚜甯︾殑 Location.png銆? *
 *  2. 閾炬帴妯″潡(ConnectivityModule) 1*4 甯冨眬
 *     涓?鎺у埗涓績缇庡寲(CCBeautyAll) 鐨?"閾炬帴妯″潡甯冨眬璁剧疆 1*4" 鏁堟灉涓€鑷达細
 *     hook CCUIModuleSettingsManager 鐨?moduleLayoutSizeForOrientation:锛? *     瀵硅繛鎺ユā鍧楄繑鍥?1 琛?x 4 鍒楃殑甯冨眬灏哄銆? *
 * 鍋忓ソ璁剧疆鍐欏湪 com.misakaproject.plampyCC锛堜笌 PlampyCC 鍚屼竴鍩燂級锛? * 閿悕浠?kCce 寮€澶达紝涓庡師鎻掍欢閿簰涓嶅啿绐併€? */

#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

#define PREF_DOMAIN "com.misakaproject.plampyCC"

static BOOL cce_enabled(void) {
    CFBooleanRef v = (CFBooleanRef)CFPreferencesCopyAppValue(CFSTR("kCceEnabled"), CFSTR(PREF_DOMAIN));
    BOOL en = (v == kCFBooleanTrue);
    if (v) CFRelease(v);
    return en;
}

static BOOL cce_layout_enabled(void) {
    CFBooleanRef v = (CFBooleanRef)CFPreferencesCopyAppValue(CFSTR("kCceConnectivityLayoutEnabled"), CFSTR(PREF_DOMAIN));
    BOOL en = (v == kCFBooleanTrue);
    if (v) CFRelease(v);
    return en;
}

static NSString *cce_layout_mode(void) {
    CFStringRef v = (CFStringRef)CFPreferencesCopyAppValue(CFSTR("kCceConnectivityLayoutMode"), CFSTR(PREF_DOMAIN));
    NSString *s = nil;
    if (v) {
        s = [(__bridge NSString *)v copy];
        CFRelease(v);
    }
    return s ?: @"1x4";
}

/** 浠庡璞¤韩涓婂敖閲忓彇鍒版ā鍧楁爣璇嗙锛堜笉鍚?iOS 鐗堟湰瀛楁鍚嶄笉鍚岋級 */
static NSString *cce_module_identifier(id obj) {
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

static BOOL cce_is_location_module(id obj) {
    NSString *mid = cce_module_identifier(obj);
    if (!mid) return NO;
    return [mid.lowercaseString containsString:@"location"];
}

static BOOL cce_is_connectivity_module(id obj) {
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

/** 閫掑綊鏇挎崲瑙嗗浘鏍戦噷鐨勫浘鏍?*/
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

#pragma mark - 1. 瀹氫綅鍥炬爣鏇挎崲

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

#pragma mark - 2. 閾炬帴妯″潡 1*4 甯冨眬

%hook CCUIModuleSettingsManager

- (CGSize)moduleLayoutSizeForOrientation:(long long)orientation {
    CGSize size = %orig;
    if (!cce_enabled() || !cce_layout_enabled()) return size;
    if (!cce_is_connectivity_module(self)) return size;

    NSString *mode = cce_layout_mode();
    // "1x4" = 1 琛?4 鍒?-> width=鍒楁暟=4, height=琛屾暟=1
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
