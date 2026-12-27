include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PlampyCCExtras

PlampyCCExtras_FILES = Tweak.xm
PlampyCCExtras_CFLAGS = -fobjc-arc -Wno-unused-variable
PlampyCCExtras_FRAMEWORKS = UIKit Foundation CoreGraphics
PlampyCCExtras_PRIVATE_FRAMEWORKS =
PlampyCCExtras_LIBRARIES =

# 与 CCBeautyAll 中真正实现 1x4 的 kongzhimeihua.dylib 一致，使用 thin arm64
# 避免 arm64e ptrauth ABI v2 切片在旧版越狱环境下无法加载
ARCHS = arm64
TARGET = iphone:latest:14.0

# 过滤器：注入 SpringBoard（与原 PlampyCC 一致）
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
