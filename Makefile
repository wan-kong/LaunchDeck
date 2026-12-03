.PHONY: dev check build format
dev:
	swift run LaunchDeck
check:
	swift format lint --strict --recursive Package.swift Sources Tests
	swift build -Xswiftc -warnings-as-errors
	swift test --parallel
	swift run --skip-build LaunchDeck --check
build:
	bash scripts/build.sh
format:
	swift format format --in-place --recursive Package.swift Sources Tests
