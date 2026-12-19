THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:15.6:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = GeminiApp

GeminiApp_FILES = main.m AppDelegate.m GeminiViewController.m
GeminiApp_FRAMEWORKS = UIKit Foundation WebKit
GeminiApp_CFLAGS = -fobjc-arc -Wall -Wextra
GeminiApp_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
