CC := xcrun -sdk iphoneos clang
ARCH := arm64
MIN_IOS := 15.0
BUILD_DIR := build
SRC_DIR := src
DIAG ?= 0

COMMON_FLAGS := -arch $(ARCH) -mios-version-min=$(MIN_IOS) -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -shared
BASE_FRAMEWORKS := -framework UIKit -framework Foundation -framework CoreGraphics

ifeq ($(DIAG),1)
NOADS_EXTRA_FLAGS := -DCNA_DIAG=1
else
NOADS_EXTRA_FLAGS :=
endif

TWEAKS := \
	$(BUILD_DIR)/CafeTweakSettings.dylib \
	$(BUILD_DIR)/CafeNoAds.dylib \
	$(BUILD_DIR)/CafeLinkExternal.dylib \
	$(BUILD_DIR)/CafeTabBar.dylib

.PHONY: all clean package

all: $(TWEAKS)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/CafeTweakSettings.dylib: $(SRC_DIR)/CafeTweakSettings.m | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) -install_name @rpath/CafeTweakSettings.dylib \
		$(BASE_FRAMEWORKS) \
		-o $@ $<
	codesign --force --sign - $@

$(BUILD_DIR)/CafeNoAds.dylib: $(SRC_DIR)/CafeNoAds.m | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) $(NOADS_EXTRA_FLAGS) -install_name @rpath/CafeNoAds.dylib \
		$(BASE_FRAMEWORKS) -framework WebKit \
		-o $@ $<
	codesign --force --sign - $@

$(BUILD_DIR)/CafeLinkExternal.dylib: $(SRC_DIR)/CafeLinkExternal.m | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) -install_name @rpath/CafeLinkExternal.dylib \
		$(BASE_FRAMEWORKS) -framework WebKit \
		-o $@ $<
	codesign --force --sign - $@

$(BUILD_DIR)/CafeTabBar.dylib: $(SRC_DIR)/CafeTabBar.m | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) -install_name @rpath/CafeTabBar.dylib \
		$(BASE_FRAMEWORKS) \
		-o $@ $<
	codesign --force --sign - $@

package: all
	cd $(BUILD_DIR) && zip -q -r NaverCafeTweaks.zip *.dylib

clean:
	rm -rf $(BUILD_DIR)
