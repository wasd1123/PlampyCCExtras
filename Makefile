include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PlampyCCExtras

PlampyCCExtras_FILES = Tweak.xm
PlampyCCExtras_CFLAGS = -fobjc-arc -Wno-unused-variable
PlampyCCExtras_FRAMEWORKS = UIKit Foundation CoreGraphics
PlampyCCExtras_PRIVATE_FRAMEWORKS =
PlampyCCExtras_LIBRARIES =

# 与 CCBeautyAll 中真正实现 1x4 的 kongzhimeihua.dylib 完全一致：
# thin arm64e, cpusubtype 0x80000002 (ptrauth ABI v2 / versioned ABI 0)
# arm64e SpringBoard 不兼容 arm64 dylib，必须编 arm64e
ARCHS = arm64e
TARGET = iphone:latest:15.0

# 过滤器：注入 SpringBoard（与原 PlampyCC 一致）
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
