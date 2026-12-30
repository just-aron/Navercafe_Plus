CC := xcrun -sdk iphoneos clang
ARCH := arm64
MIN_IOS := 15.0
VERSION ?= 1.0.0
PACKAGE_ID := com.local.navercafetweaks
BUILD_DIR := build
SRC_DIR := src
DIAG ?= 0

DYLIB_NAME := NaverCafeTweaks.dylib
PLIST_NAME := NaverCafeTweaks.plist
DYLIB := $(BUILD_DIR)/$(DYLIB_NAME)

DEB_ROOTLESS := $(BUILD_DIR)/NaverCafeTweaks_$(VERSION)_iphoneos-arm64.deb
DEB_ROOTFUL := $(BUILD_DIR)/NaverCafeTweaks_$(VERSION)_iphoneos-arm.deb

SOURCES := \
	$(SRC_DIR)/CafeTweakSettings.m \
	$(SRC_DIR)/CafeNoAds.m \
	$(SRC_DIR)/CafeLinkExternal.m \
	$(SRC_DIR)/CafeTabBar.m

COMMON_FLAGS := -arch $(ARCH) -mios-version-min=$(MIN_IOS) -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -shared
FRAMEWORKS := -framework UIKit -framework Foundation -framework CoreGraphics -framework WebKit

ifeq ($(DIAG),1)
EXTRA_FLAGS := -DCNA_DIAG=1
else
EXTRA_FLAGS :=
endif

.PHONY: all dylib deb package clean

all: dylib deb

package: all

dylib: $(DYLIB)

deb: $(DEB_ROOTLESS) $(DEB_ROOTFUL)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(DYLIB): $(SOURCES) | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) $(EXTRA_FLAGS) -install_name @rpath/$(DYLIB_NAME) \
		$(FRAMEWORKS) \
		-o $@ $(SOURCES)
	codesign --force --sign - $@

$(DEB_ROOTLESS): $(DYLIB) $(PLIST_NAME)
	rm -rf $(BUILD_DIR)/pkg-rootless
	mkdir -p $(BUILD_DIR)/pkg-rootless/DEBIAN
	mkdir -p $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries
	cp $(DYLIB) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DYLIB_NAME)
	cp $(PLIST_NAME) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootless/DEBIAN
	chmod 0755 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(PLIST_NAME)
	printf 'Package: $(PACKAGE_ID)\nName: NaverCafeTweaks\nVersion: $(VERSION)\nArchitecture: iphoneos-arm64\nDescription: All-in-one tweak for Naver Cafe (ad removal, external links, tab bar editor, settings).\nMaintainer: NaverCafeTweaks\nAuthor: NaverCafeTweaks\nSection: Tweaks\nDepends: mobilesubstrate | ellekit\n\n' > $(BUILD_DIR)/pkg-rootless/DEBIAN/control
	chmod 0644 $(BUILD_DIR)/pkg-rootless/DEBIAN/control
	dpkg-deb -Zxz --root-owner-group -b $(BUILD_DIR)/pkg-rootless $@

$(DEB_ROOTFUL): $(DYLIB) $(PLIST_NAME)
	rm -rf $(BUILD_DIR)/pkg-rootful
	mkdir -p $(BUILD_DIR)/pkg-rootful/DEBIAN
	mkdir -p $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries
	cp $(DYLIB) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DYLIB_NAME)
	cp $(PLIST_NAME) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootful/DEBIAN
	chmod 0755 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(PLIST_NAME)
	printf 'Package: $(PACKAGE_ID)\nName: NaverCafeTweaks\nVersion: $(VERSION)\nArchitecture: iphoneos-arm\nDescription: All-in-one tweak for Naver Cafe (ad removal, external links, tab bar editor, settings).\nMaintainer: NaverCafeTweaks\nAuthor: NaverCafeTweaks\nSection: Tweaks\nDepends: mobilesubstrate | ellekit\n\n' > $(BUILD_DIR)/pkg-rootful/DEBIAN/control
	chmod 0644 $(BUILD_DIR)/pkg-rootful/DEBIAN/control
	dpkg-deb -Zxz --root-owner-group -b $(BUILD_DIR)/pkg-rootful $@

clean:
	rm -rf $(BUILD_DIR)
