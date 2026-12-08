APP := build/Music\ Pulse.app
CONTENTS := $(APP)/Contents
SOURCES := Sources/main.m Sources/PulseEngine.m Sources/PulseRoute.m Sources/PulseRenderer.c
HEADERS := $(wildcard Sources/*.h)
FLAGS := -std=gnu11 -Wall -Wextra -Wno-unused-parameter -O2 -mmacosx-version-min=14.2
SIGN_IDENTITY ?= -

.PHONY: all test
all: $(CONTENTS)/_CodeSignature/CodeResources

$(CONTENTS)/MacOS/MusicPulse: $(SOURCES) $(HEADERS)
	mkdir -p "build/Music Pulse.app/Contents/MacOS"
	xcrun clang $(FLAGS) -fobjc-arc -fblocks $(SOURCES) -framework AppKit -framework CoreAudio -framework Foundation -o "$@"

$(CONTENTS)/Info.plist: Info.plist
	mkdir -p "build/Music Pulse.app/Contents"
	cp "$<" "$@"

$(CONTENTS)/_CodeSignature/CodeResources: $(CONTENTS)/MacOS/MusicPulse $(CONTENTS)/Info.plist
	codesign --force --sign "$(SIGN_IDENTITY)" --timestamp=none "build/Music Pulse.app"

test: build/renderer-tests build/engine-tests
	./build/renderer-tests
	./build/engine-tests

build/renderer-tests: Tests/PulseRendererTests.c Sources/PulseRenderer.c Sources/PulseRenderer.h
	mkdir -p build
	xcrun clang $(FLAGS) -ISources Tests/PulseRendererTests.c Sources/PulseRenderer.c -o "$@"

build/engine-tests: Tests/PulseEngineTests.m Sources/PulseEngine.m $(HEADERS)
	mkdir -p build
	xcrun clang $(FLAGS) -fobjc-arc -fblocks -ISources Tests/PulseEngineTests.m Sources/PulseEngine.m -framework Foundation -o "$@"
