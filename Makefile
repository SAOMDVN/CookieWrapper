TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = CookieWrapper

CookieWrapper_FILES = Tweak.x
CookieWrapper_CFLAGS = -fobjc-arc
CookieWrapper_FRAMEWORKS = WebKit Foundation

include $(THEOS_MAKE_PATH)/library.mk
