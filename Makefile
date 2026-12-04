SDK_VERSION := $(shell xcrun --show-sdk-version)
LINKER_FLAGS := -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker $(SDK_VERSION)

.PHONY: dev check build format
dev:
	swift run $(LINKER_FLAGS) LaunchDeck
check:
	swift format lint --strict --recursive Package.swift Sources Tests
	swift build -Xswiftc -warnings-as-errors $(LINKER_FLAGS)
	swift test --parallel
	swift run --skip-build LaunchDeck --check
build:
	bash scripts/build.sh
format:
	swift format format --in-place --recursive Package.swift Sources Tests
