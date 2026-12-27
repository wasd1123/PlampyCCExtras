/**
 * PlampyCCExtras 1.0.14 — SAFE DIAGNOSTIC BUILD (zero hooks)
 *
 * 1.0.13 首次真正注入 SpringBoard 后立即触发崩溃/死机，说明崩溃来自 hook 安装
 * 或 hook 回调，而不是注入链路本身。此版本故意不安装任何 hook、不注册任何通知、
 * 不派发任何异步任务，只在 %ctor 中用纯 C 写诊断日志，保证 SpringBoard 100% 不崩。
 *
 * 诊断输出：
 *   /var/mobile/Library/Preferences/plampycc_extras.log
 *   /var/jb/var/mobile/Library/Preferences/plampycc_extras.log
 *   /private/var/mobile/Library/Preferences/plampycc_extras.log
 *   /tmp/plampycc_extras.log
 *   偏好域 com.misakaproject.plampyCC 的 cce_diag 键（仅最后一条）
 */

#import <substrate.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

#define PLAMPY_DOMAIN CFSTR("com.misakaproject.plampyCC")

static void cce_log_c(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);

    static const char *paths[] = {
        "/var/mobile/Library/Preferences/plampycc_extras.log",
        "/var/jb/var/mobile/Library/Preferences/plampycc_extras.log",
        "/private/var/mobile/Library/Preferences/plampycc_extras.log",
        "/tmp/plampycc_extras.log",
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *fp = fopen(paths[i], "a");
        if (fp) {
            fprintf(fp, "%s\n", buf);
            fclose(fp);
        }
    }
    CFStringRef s = CFStringCreateWithCString(NULL, buf, kCFStringEncodingUTF8);
    if (s) {
        CFPreferencesSetAppValue(CFSTR("cce_diag"), s, PLAMPY_DOMAIN);
        CFPreferencesAppSynchronize(PLAMPY_DOMAIN);
        CFRelease(s);
    }
}

static void cce_report_class(const char *name, const char *selName) {
    Class cls = objc_getClass(name);
    if (!cls) {
        cce_log_c("class %s = MISSING", name);
        return;
    }
    SEL sel = sel_registerName(selName);
    Method m = class_getInstanceMethod(cls, sel);
    cce_log_c("class %s = OK, method %s = %s", name, selName, m ? "YES" : "NO");
}

%ctor {
    const char *proc = getprogname();
    cce_log_c("=== PlampyCCExtras 1.0.14 SAFE loaded, proc=%s (NO HOOKS INSTALLED) ===",
              proc ? proc : "?");

    CFPreferencesAppSynchronize(PLAMPY_DOMAIN);
    CFPropertyListRef enabled = CFPreferencesCopyAppValue(CFSTR("kLinkModuleLayoutEnabled"), PLAMPY_DOMAIN);
    CFPropertyListRef mode = CFPreferencesCopyAppValue(CFSTR("kLinkModuleLayoutMode"), PLAMPY_DOMAIN);
    const char *enabledStr = "nil";
    char enabledBuf[16];
    if (enabled) {
        if (CFGetTypeID(enabled) == CFBooleanGetTypeID()) {
            enabledStr = CFBooleanGetValue((CFBooleanRef)enabled) ? "true" : "false";
        } else {
            snprintf(enabledBuf, sizeof(enabledBuf), "type=%lu", (unsigned long)CFGetTypeID(enabled));
            enabledStr = enabledBuf;
        }
    }
    const char *modeStr = "nil";
    char modeBuf[32];
    if (mode) {
        if (CFGetTypeID(mode) == CFNumberGetTypeID()) {
            long mv = 0;
            CFNumberGetValue((CFNumberRef)mode, kCFNumberLongType, &mv);
            snprintf(modeBuf, sizeof(modeBuf), "%ld", mv);
            modeStr = modeBuf;
        } else if (CFGetTypeID(mode) == CFStringGetTypeID()) {
            char tmp[32];
            if (CFStringGetCString((CFStringRef)mode, tmp, sizeof(tmp), kCFStringEncodingUTF8)) {
                snprintf(modeBuf, sizeof(modeBuf), "\"%s\"", tmp);
                modeStr = modeBuf;
            } else {
                modeStr = "string(too-long)";
            }
        } else {
            snprintf(modeBuf, sizeof(modeBuf), "type=%lu", (unsigned long)CFGetTypeID(mode));
            modeStr = modeBuf;
        }
    }
    cce_log_c("prefs: enabled=%s mode=%s", enabledStr, modeStr);
    if (enabled) CFRelease(enabled);
    if (mode) CFRelease(mode);

    cce_report_class("CCUIModuleSettingsManager", "moduleSettingsForModuleIdentifier:prototypeSize:");
    cce_report_class("CCUIModuleSettings", "initWithPortraitLayoutSize:landscapeLayoutSize:");
    cce_report_class("CCUIConnectivityModuleViewController", "viewWillLayoutSubviews");
    cce_report_class("CCUIConnectivityModuleViewController", "numOfColsCompressed");
    cce_report_class("CCUIConnectivityModuleViewController", "numOfRowsCompressed");
    cce_report_class("CCUIConnectivityAirDropViewController", "viewWillLayoutSubviews");
    cce_report_class("CCUIContentModuleContainerViewController", "buttonTapped:");
    cce_log_c("=== SAFE DIAGNOSTIC COMPLETE ===");
}
