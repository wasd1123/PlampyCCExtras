include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PlampyCCExtras

PlampyCCExtras_FILES = Tweak.xm
PlampyCCExtras_CFLAGS = -fobjc-arc -Wno-unused-variable
PlampyCCExtras_FRAMEWORKS = UIKit Foundation CoreGraphics
PlampyCCExtras_PRIVATE_FRAMEWORKS =
PlampyCCExtras_LIBRARIES =

ARCHS = arm64 arm64e
TARGET = iphone:latest:14.0

# 过滤器：注入 SpringBoard（与原 PlampyCC 一致）
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
