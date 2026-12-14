# Uses the Xcode app even when xcode-select points at the Command Line Tools.
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer

.PHONY: project open test test-live tokens check-tokens snapshots build-ios build-mac clean

project:            ## Generate Ivynote.xcodeproj from project.yml
	xcodegen generate

open: project       ## Generate and open in Xcode
	open Ivynote.xcodeproj

tokens:             ## Generate RenderTokens.swift from spec/render/tokens.json
	python3 scripts/gen-render-tokens.py

check-tokens:       ## Verify RenderTokens.swift is up to date with tokens.json
	python3 scripts/gen-render-tokens.py --check

snapshots:          ## Regenerate macOS TextKit 2 fixture snapshots under spec/render/apple/
	cd IvynoteKit && IVY_WRITE_SNAPSHOTS=1 swift test --filter RenderSnapshotAndPerfTests/testRenderAllFixturesToPNG

test:               ## IvynoteKit unit tests (no simulator needed)
	cd IvynoteKit && swift test

test-live:          ## Also run against a disposable server: make test-live SERVER=http://127.0.0.1:18080
	cd IvynoteKit && IVY_TEST_SERVER=$(SERVER) swift test

build-ios: project  ## Compile for the iOS Simulator (signed ad hoc)
	xcodebuild -project Ivynote.xcodeproj -scheme Ivynote -destination 'generic/platform=iOS Simulator' -derivedDataPath build build

build-mac: project  ## Compile for macOS (signed ad hoc)
	xcodebuild -project Ivynote.xcodeproj -scheme Ivynote -destination 'platform=macOS' -derivedDataPath build build

clean:
	rm -rf build IvynoteKit/.build Ivynote.xcodeproj
