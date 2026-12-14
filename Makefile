# Uses the Xcode app even when xcode-select points at the Command Line Tools.
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer

# Every build first syncs the shared render spec from ivynote into spec/render/,
# stamps spec/render/VERSION and regenerates RenderTokens.swift (see
# scripts/sync-render-spec.sh): ../ivynote if present, else ivynote@IVYNOTE_SPEC_REF
# from GitHub. Commit spec/render with your change. With CI set (or
# IVYNOTE_SPEC_SYNC=0) it only checks the committed copy against the stamp, so
# CI and release builds ship exactly what is committed.
IVYNOTE_SPEC_REF ?= main
export IVYNOTE_SPEC_REF

.PHONY: sync-spec check-spec project open test test-live test-release tokens check-tokens snapshots build-ios build-mac clean

sync-spec:          ## Sync spec/render from ivynote and regenerate RenderTokens.swift
	bash scripts/sync-render-spec.sh

check-spec:         ## Check spec/render matches spec/render/VERSION
	bash scripts/sync-render-spec.sh --check

project: sync-spec  ## Sync the spec, then generate Ivynote.xcodeproj from project.yml
	xcodegen generate

open: project       ## Generate and open in Xcode
	open Ivynote.xcodeproj

tokens:             ## Generate RenderTokens.swift from spec/render/tokens.json
	python3 scripts/gen-render-tokens.py

check-tokens:       ## Verify RenderTokens.swift is up to date with tokens.json
	python3 scripts/gen-render-tokens.py --check

snapshots: sync-spec ## Regenerate macOS TextKit 2 fixture snapshots under spec/render/apple/
	cd IvynoteKit && IVY_WRITE_SNAPSHOTS=1 swift test --filter RenderSnapshotAndPerfTests/testRenderAllFixturesToPNG

test: sync-spec     ## IvynoteKit unit tests (no simulator needed)
	cd IvynoteKit && swift test

test-release: sync-spec ## IvynoteKit release-configuration build
	cd IvynoteKit && swift build -c release

test-live: sync-spec ## Also run against a disposable server: make test-live SERVER=http://127.0.0.1:18080
	cd IvynoteKit && IVY_TEST_SERVER=$(SERVER) swift test

build-ios: project  ## Compile for the iOS Simulator (signed ad hoc)
	xcodebuild -project Ivynote.xcodeproj -scheme Ivynote -destination 'generic/platform=iOS Simulator' -derivedDataPath build build

build-mac: project  ## Compile for macOS (signed ad hoc)
	xcodebuild -project Ivynote.xcodeproj -scheme Ivynote -destination 'platform=macOS' -derivedDataPath build build

clean:
	rm -rf build IvynoteKit/.build Ivynote.xcodeproj
