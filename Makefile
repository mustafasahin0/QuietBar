VERSION := 1.1.0
APP := QuietBar.app
BIN := $(APP)/Contents/MacOS/QuietBar
PLIST := $(APP)/Contents/Info.plist
ICNS := Resources/AppIcon.icns
BUNDLE_ICNS := $(APP)/Contents/Resources/AppIcon.icns
DMG := dist/QuietBar-$(VERSION)-universal.dmg

C_SRCS := src/QBAudioMath.c
OBJC_SRCS := src/QBAudioEngine.m src/QBStatusDisplay.m src/QBPopover.m src/QBAlertBanner.m src/QBAppDelegate.m src/main.m
HEADERS := src/QBAudioMath.h src/QBAudioEngine.h src/QBStatusDisplay.h src/QBPopover.h src/QBAlertBanner.h src/QBAppDelegate.h

CFLAGS := -Oz -flto -fvisibility=hidden -fno-exceptions -fno-unwind-tables -fno-asynchronous-unwind-tables -Wall -Wextra -Werror -Wno-unused-parameter -mmacosx-version-min=13.0
OBJC_FLAGS := -fobjc-arc -fno-objc-exceptions
TEST_CFLAGS := -Os -Wall -Wextra -Werror -Wno-unused-parameter -mmacosx-version-min=13.0
LDFLAGS := -Wl,-dead_strip -Wl,-objc_stubs_small \
           -framework AppKit \
           -framework AVFoundation \
           -framework CoreAudio \
           -framework CoreText \
           -framework QuartzCore \
           -framework ServiceManagement

.PHONY: all universal test icon preview dmg install run clean

all: $(BIN) $(PLIST) $(BUNDLE_ICNS)
	codesign --force --deep --sign - $(APP)

$(BIN): $(C_SRCS) $(OBJC_SRCS) $(HEADERS)
	@mkdir -p $(APP)/Contents/MacOS /tmp/qb-build
	clang $(CFLAGS) -c src/QBAudioMath.c -o /tmp/qb-build/QBAudioMath.o
	clang $(CFLAGS) $(OBJC_FLAGS) $(LDFLAGS) /tmp/qb-build/QBAudioMath.o $(OBJC_SRCS) -o $(BIN)
	strip -x $(BIN)
	rm -rf /tmp/qb-build

universal: $(PLIST) $(BUNDLE_ICNS)
	@mkdir -p $(APP)/Contents/MacOS /tmp/qb-build
	clang $(CFLAGS) -arch arm64 -c src/QBAudioMath.c -o /tmp/qb-build/QBAudioMath-arm64.o
	clang $(CFLAGS) -arch arm64 $(OBJC_FLAGS) $(LDFLAGS) /tmp/qb-build/QBAudioMath-arm64.o $(OBJC_SRCS) -o /tmp/qb-build/QuietBar-arm64
	clang $(CFLAGS) -arch x86_64 -c src/QBAudioMath.c -o /tmp/qb-build/QBAudioMath-x86_64.o
	clang $(CFLAGS) -arch x86_64 $(OBJC_FLAGS) $(LDFLAGS) /tmp/qb-build/QBAudioMath-x86_64.o $(OBJC_SRCS) -o /tmp/qb-build/QuietBar-x86_64
	lipo -create /tmp/qb-build/QuietBar-arm64 /tmp/qb-build/QuietBar-x86_64 -output $(BIN)
	strip -x $(BIN)
	rm -rf /tmp/qb-build
	codesign --force --deep --sign - $(APP)

test: src/QBAudioMath.c src/QBAudioMath.h tests/test_quietbar.m
	@mkdir -p /tmp/qb-build
	clang $(TEST_CFLAGS) -c src/QBAudioMath.c -o /tmp/qb-build/QBAudioMath-test.o
	clang $(TEST_CFLAGS) $(OBJC_FLAGS) /tmp/qb-build/QBAudioMath-test.o tests/test_quietbar.m -lm -o /tmp/qb-build/test_quietbar
	/tmp/qb-build/test_quietbar
	rm -rf /tmp/qb-build

$(ICNS): scripts/make_icon.m
	@mkdir -p Resources docs /tmp/QuietBar.iconset
	clang -Os -fobjc-arc -framework AppKit -framework CoreGraphics scripts/make_icon.m -o /tmp/qb_make_icon
	/tmp/qb_make_icon /tmp/QuietBar.iconset docs/icon.png
	iconutil -c icns /tmp/QuietBar.iconset -o $(ICNS)
	rm -rf /tmp/QuietBar.iconset /tmp/qb_make_icon

icon: $(ICNS)

preview: scripts/make_preview.m
	@mkdir -p docs
	clang -Os -fobjc-arc -framework AppKit -framework CoreGraphics -framework CoreText scripts/make_preview.m -o /tmp/qb_make_preview
	/tmp/qb_make_preview docs/preview.png
	rm -f /tmp/qb_make_preview

$(BUNDLE_ICNS): $(ICNS)
	@mkdir -p $(APP)/Contents/Resources
	cp $(ICNS) $(BUNDLE_ICNS)

$(PLIST): Info.plist
	@mkdir -p $(APP)/Contents
	cp Info.plist $(PLIST)

dmg: universal
	@mkdir -p dist
	rm -rf /tmp/qb-dmg-stage $(DMG)
	mkdir -p /tmp/qb-dmg-stage
	cp -R $(APP) /tmp/qb-dmg-stage/
	ln -s /Applications /tmp/qb-dmg-stage/Applications
	hdiutil create -volname "QuietBar" -srcfolder /tmp/qb-dmg-stage -ov -format UDZO $(DMG)
	rm -rf /tmp/qb-dmg-stage
	@ls -lh $(DMG)

install: universal
	rm -rf /Applications/$(APP)
	cp -R $(APP) /Applications/$(APP)

run: all
	open $(APP)

clean:
	rm -rf $(APP) dist /tmp/qb-build
