ARCHS = arm64
# Nếu build cho Jailbreak hỗ trợ arm64e, có thể đổi thành: ARCHS = arm64 arm64e
TARGET := iphone:clang:latest:13.0
INSTALL_TARGET_PROCESSES = TravelTown

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AutoMerge

# Dùng Logos internal generator (ObjC runtime) để KHÔNG phụ thuộc CydiaSubstrate.framework,
# giúp .dylib chạy độc lập khi inject trực tiếp vào IPA Non-Jailbreak.
AutoMerge_LOGOS_DEFAULT_GENERATOR = internal

AutoMerge_FILES = \
	Sources/Tweak.xm \
	Sources/AMTouchSimulator.m \
	Sources/AMBoardAnalyzer.m \
	Sources/AMFloatingMenu.m

AutoMerge_CFLAGS = -fobjc-arc -ISources -Wno-deprecated-declarations
AutoMerge_FRAMEWORKS = UIKit CoreGraphics Foundation QuartzCore Metal CoreImage

include $(THEOS)/makefiles/tweak.mk
