KIT := Packages/BodVodKit
APP := build/BodVod.app

.PHONY: help build test test-verbose app app-debug bundle release clean

help:
	@echo "BodVod"
	@echo ""
	@echo "  make build         compile the engine (works without Xcode)"
	@echo "  make test          run the engine test suite"
	@echo "  make test-verbose  run tests with diagnostic notes"
	@echo "  make app           launch the SwiftUI interface on macOS"
	@echo "  make app-debug     same, in the foreground with stdout attached"
	@echo "  make clean         remove build artifacts"
	@echo ""
	@echo "  FILTER=plate make test    run only matching cases"

build:
	swift build --package-path $(KIT)

test:
	@swift run --package-path $(KIT) BodVodTestRunner $(if $(FILTER),--filter $(FILTER),)

test-verbose:
	@swift run --package-path $(KIT) BodVodTestRunner --verbose $(if $(FILTER),--filter $(FILTER),)

# Runs the real SwiftUI views in a macOS window. Xcode is not required — SwiftUI
# compiles against the Command Line Tools macOS SDK — so this is how the interface
# gets looked at before an iOS app target exists.
#
# Wrapped in a real .app rather than run as a bare executable: without a bundle
# macOS gives the process no Dock icon and no dependable Command-Tab entry, so the
# window is there but unreachable.
app: bundle
	@open $(APP)
	@echo "BodVod launched — it is in the Dock and Command-Tab."

bundle: build
	@rm -rf $(APP)
	@mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	@cp "$$(swift build --package-path $(KIT) --show-bin-path)/BodVodDemo" \
		$(APP)/Contents/MacOS/BodVod
	@cp -R "$$(swift build --package-path $(KIT) --show-bin-path)/BodVodKit_BodVodCore.bundle" \
		$(APP)/Contents/Resources/
	@cp Apps/BodVodDemo-Info.plist $(APP)/Contents/Info.plist
	@echo "built $(APP)"

# Run in the foreground with stdout attached, for debugging the UI.
app-debug: bundle
	$(APP)/Contents/MacOS/BodVod

release:
	swift build -c release --package-path $(KIT)

clean:
	rm -rf $(KIT)/.build build
