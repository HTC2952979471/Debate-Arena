SHELL := /bin/bash
APP := build/辩论场.app
SWIFT := xcrun swiftc -target arm64-apple-macosx14.0 -module-cache-path "$(CURDIR)/.build/modules"

.PHONY: build test package
build:
	mkdir -p "$(APP)/Contents/MacOS" .build/modules
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	plutil -lint "$(APP)/Contents/Info.plist"
	$(SWIFT) Sources/*.swift -o "$(APP)/Contents/MacOS/DebateArena"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict "$(APP)"

test:
	bash Tests/test.sh

package: build
	ditto -c -k --keepParent --norsrc "$(APP)" build/DebateArena-macOS-arm64.zip
