THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:15.6:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = GeminiVPNCC

GeminiVPNCC_FILES = GeminiVPNCC.m
GeminiVPNCC_BUNDLE_NAME = GeminiVPNCC
GeminiVPNCC_INSTALL_PATH = /Library/ControlCenter/Bundles
GeminiVPNCC_PRIVATE_FRAMEWORKS = ControlCenterUIKit
GeminiVPNCC_FRAMEWORKS = UIKit Foundation NetworkExtension
GeminiVPNCC_CFLAGS = -fobjc-arc -Wall -Wextra

include $(THEOS_MAKE_PATH)/bundle.mk
