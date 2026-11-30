APP := build/SpaceKeeper.app
BIN := $(APP)/Contents/MacOS/SpaceKeeper
SOURCES := $(wildcard Sources/SpaceKeeper/*.swift)
ARCH := $(shell uname -m)
TARGET := $(ARCH)-apple-macos26.0
SWIFTC := xcrun swiftc -swift-version 5 -target $(TARGET) -module-cache-path build/cache -import-objc-header Sources/Bridge/Bridge.h

.PHONY: all test diagnose
all: build/SpaceKeeper.zip

build/Bridge.o: Sources/Bridge/Bridge.m Sources/Bridge/Bridge.h
	mkdir -p build
	xcrun clang -target $(TARGET) -fobjc-arc -c $< -o $@

build/SpaceKeeper: $(SOURCES) build/Bridge.o
	mkdir -p $(@D)
	$(SWIFTC) -O $(SOURCES) build/Bridge.o -o $@

build/SpaceKeeper.icns: Resources/SpaceKeeper.png
	mkdir -p build/SpaceKeeper.iconset
	for size in 16 32 128 256 512; do \
		base="build/SpaceKeeper.iconset/icon_$${size}x$${size}"; \
		sips -z "$$size" "$$size" "$<" --out "$$base.png" >/dev/null && \
		sips -z "$$((size * 2))" "$$((size * 2))" "$<" --out "$${base}@2x.png" >/dev/null || exit 1; \
	done
	iconutil -c icns build/SpaceKeeper.iconset -o $@

build/SpaceKeeper.zip: build/SpaceKeeper build/SpaceKeeper.icns Info.plist LICENSE NOTICE.md scripts/package.sh
	sh scripts/package.sh

diagnose: all
	$(BIN) --diagnose

CORE := $(filter-out Sources/SpaceKeeper/main.swift Sources/SpaceKeeper/App.swift Sources/SpaceKeeper/MainView.swift Sources/SpaceKeeper/AboutView.swift Sources/SpaceKeeper/Updates.swift,$(SOURCES))
FIXTURE := build/TestFixture.app/Contents/MacOS/TestFixture
$(FIXTURE): $(CORE) Tests/Fixture.swift build/Bridge.o Info.plist
	mkdir -p $(@D)
	cp Info.plist build/TestFixture.app/Contents/
	/usr/libexec/PlistBuddy -c 'Set CFBundleExecutable TestFixture' build/TestFixture.app/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set CFBundleIdentifier local.keepdesktop.TestFixture' build/TestFixture.app/Contents/Info.plist
	$(SWIFTC) -parse-as-library $(CORE) Tests/Fixture.swift build/Bridge.o -o $@

.PHONY: fixture
fixture: $(FIXTURE)
	$(FIXTURE)

build/model-tests: Tests/ModelTests.swift Sources/SpaceKeeper/Model.swift build/Bridge.o
	$(SWIFTC) -parse-as-library Sources/SpaceKeeper/Model.swift Tests/ModelTests.swift build/Bridge.o -o $@

build/update-tests: Tests/UpdateTests.swift Sources/SpaceKeeper/Updates.swift Sources/SpaceKeeper/Model.swift build/Bridge.o
	$(SWIFTC) -parse-as-library $(filter %.swift,$^) build/Bridge.o -o $@

test: build/model-tests build/update-tests
	build/model-tests
	build/update-tests
