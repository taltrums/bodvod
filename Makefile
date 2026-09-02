KIT := Packages/BodVodKit

.PHONY: help build test test-verbose app release clean

help:
	@echo "BodVod"
	@echo ""
	@echo "  make build         compile the engine (works without Xcode)"
	@echo "  make test          run the engine test suite"
	@echo "  make test-verbose  run tests with diagnostic notes"
	@echo "  make app           launch the SwiftUI interface on macOS"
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
app:
	swift run --package-path $(KIT) BodVodDemo

release:
	swift build -c release --package-path $(KIT)

clean:
	rm -rf $(KIT)/.build
