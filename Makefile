# MeetingFlow — Developer Makefile
# Usage: make <target>

SCHEME        := MeetingFlow
BUILD_DIR     := .build
DEBUG_DIR     := $(BUILD_DIR)/debug
RELEASE_DIR   := $(BUILD_DIR)/release
APP_NAME      := MeetingFlow.app
BUNDLE_ID     := com.meetingflow.app
APP_DEBUG     := $(BUILD_DIR)/$(APP_NAME)
APP_RELEASE   := $(RELEASE_DIR)/$(APP_NAME)
INFO_PLIST    := Sources/MeetingFlow/Info.plist
ICON_SOURCE   := assets/AppIcon.xcassets
ICON_BUILD    := $(BUILD_DIR)/app-icon
ENTITLEMENTS  := Sources/MeetingFlow/Resources/MeetingFlow.entitlements
MODEL_DIR     := Sources/MeetingFlow/Resources/Models
WHISPER_MODEL := ggml-base.en.bin
WHISPER_URL   := https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$(WHISPER_MODEL)
MACOS_DEPLOYMENT_TARGET := 14.0
MACOS_SDK_VERSION := $(shell xcrun --sdk macosx --show-sdk-version)
RELEASE_PLATFORM_FLAGS := -Xlinker -platform_version -Xlinker macos -Xlinker $(MACOS_DEPLOYMENT_TARGET) -Xlinker $(MACOS_SDK_VERSION)

# Signing Identity Detection
# Tries to find 'Apple Development' identity, falls back to ad-hoc '-'
SIGN_ID := $(shell security find-identity -v -p codesigning | awk '/"Apple Development/ {print $$2; exit}')
ifeq ($(SIGN_ID),)
    SIGN_ID := -
endif

.PHONY: all build build-release bundle bundle-release release publish run run-release test test-unit test-eval test-ai-smoke test-ai-release test-quality test-settings test-release-ai clean lint format whisper-model download-model help reset-onboarding

## Default target
all: bundle

## Build debug binary
build:
	@echo "→ Building (Debug)..."
	@swift build 2>&1

## Build release (optimized, stripped)
build-release:
	@echo "→ Building (Release)..."
	@swift build -c release $(RELEASE_PLATFORM_FLAGS) 2>&1

## Bundle: compile + wrap in a proper .app bundle with Info.plist
## REQUIRED for macOS permission dialogs (TCC) to work correctly.
## INCREMENTAL: Skips re-bundling/re-signing if bundle inputs haven't changed,
## preserving macOS TCC permissions (mic, screen recording) across runs.
CHECKSUM_FILE := $(BUILD_DIR)/bundle_checksum

$(ICON_BUILD)/Assets.car: $(ICON_SOURCE)/AppIcon.appiconset/Contents.json $(wildcard $(ICON_SOURCE)/AppIcon.appiconset/*.png)
	@mkdir -p "$(ICON_BUILD)"
	@xcrun actool "$(ICON_SOURCE)" --compile "$(ICON_BUILD)" --platform macosx --minimum-deployment-target $(MACOS_DEPLOYMENT_TARGET) --app-icon AppIcon --output-partial-info-plist "$(ICON_BUILD)/icon-info.plist"

bundle: build $(ICON_BUILD)/Assets.car
	@{ set -e; \
	CURRENT_HASH=$$(bash scripts/bundle-input-hash.sh "$(DEBUG_DIR)/MeetingFlow" "$(INFO_PLIST)" "$(ENTITLEMENTS)" "Sources/MeetingFlow/Resources" "$(ICON_BUILD)/Assets.car" Makefile scripts/bundle-input-hash.sh) || exit 1; \
	LAST_HASH=$$(cat "$(CHECKSUM_FILE)" 2>/dev/null || true); \
	if [ "$$CURRENT_HASH" = "$$LAST_HASH" ] && [ -d "$(APP_DEBUG)" ] && [ -f "$(APP_DEBUG)/Contents/MacOS/MeetingFlow" ]; then \
		echo "✓ Bundle inputs unchanged — skipping re-bundle (TCC permissions preserved)"; \
	else \
		echo "→ Packaging MeetingFlow.app bundle..."; \
		rm -rf "$(APP_DEBUG)"; \
		mkdir -p "$(APP_DEBUG)/Contents/MacOS"; \
		mkdir -p "$(APP_DEBUG)/Contents/Resources"; \
		cp "$(DEBUG_DIR)/MeetingFlow" "$(APP_DEBUG)/Contents/MacOS/MeetingFlow"; \
		cp "$(INFO_PLIST)" "$(APP_DEBUG)/Contents/Info.plist"; \
		cp "Sources/MeetingFlow/Resources/AppIcon.icns" "$(APP_DEBUG)/Contents/Resources/AppIcon.icns" || exit 1; \
		cp "$(ICON_BUILD)/Assets.car" "$(APP_DEBUG)/Contents/Resources/Assets.car"; \
		for b in "$(DEBUG_DIR)"/*.bundle; do ditto "$$b" "$(APP_DEBUG)/Contents/Resources/$$(basename "$$b")"; done; \
		mkdir -p "$(APP_DEBUG)/Contents/Frameworks"; \
		ditto "$(DEBUG_DIR)/Sparkle.framework" "$(APP_DEBUG)/Contents/Frameworks/Sparkle.framework"; \
		chmod +x "$(APP_DEBUG)/Contents/MacOS/MeetingFlow"; \
		echo "→ Signing with identity: $(SIGN_ID)"; \
		codesign --force --sign "$(SIGN_ID)" "$(APP_DEBUG)/Contents/Frameworks/Sparkle.framework"; \
		if [ "$(SIGN_ID)" = "-" ]; then \
			codesign --force --sign - \
				-i "$(BUNDLE_ID)" \
				-r='designated => identifier "$(BUNDLE_ID)"' \
				--entitlements "$(ENTITLEMENTS)" \
				--options runtime \
				"$(APP_DEBUG)"; \
		else \
			codesign --force --sign "$(SIGN_ID)" \
				-i "$(BUNDLE_ID)" \
				--entitlements "$(ENTITLEMENTS)" \
				--options runtime \
				"$(APP_DEBUG)"; \
		fi; \
		codesign --verify --deep --strict "$(APP_DEBUG)"; \
		echo "$$CURRENT_HASH" > "$(CHECKSUM_FILE)"; \
		echo "✓ App bundle ready: $(APP_DEBUG)"; \
	fi; \
	}

## Release bundle: optimized executable in a strictly signed app bundle.
bundle-release: build-release $(ICON_BUILD)/Assets.car
	@echo "→ Packaging optimized $(APP_NAME) bundle..."
	@rm -rf "$(APP_RELEASE)"
	@mkdir -p "$(APP_RELEASE)/Contents/MacOS" "$(APP_RELEASE)/Contents/Resources"
	@cp "$(RELEASE_DIR)/MeetingFlow" "$(APP_RELEASE)/Contents/MacOS/MeetingFlow"
	@cp "$(INFO_PLIST)" "$(APP_RELEASE)/Contents/Info.plist"
	@cp "Sources/MeetingFlow/Resources/AppIcon.icns" "$(APP_RELEASE)/Contents/Resources/AppIcon.icns"
	@cp "$(ICON_BUILD)/Assets.car" "$(APP_RELEASE)/Contents/Resources/Assets.car"
	@for b in "$(RELEASE_DIR)"/*.bundle; do ditto "$$b" "$(APP_RELEASE)/Contents/Resources/$$(basename "$$b")"; done
	@mkdir -p "$(APP_RELEASE)/Contents/Frameworks"
	@ditto "$(RELEASE_DIR)/Sparkle.framework" "$(APP_RELEASE)/Contents/Frameworks/Sparkle.framework"
	@chmod +x "$(APP_RELEASE)/Contents/MacOS/MeetingFlow"
	@echo "→ Signing release bundle with identity: $(SIGN_ID)"
	@codesign --force --sign "$(SIGN_ID)" "$(APP_RELEASE)/Contents/Frameworks/Sparkle.framework"
	@if [ "$(SIGN_ID)" = "-" ]; then \
		codesign --force --sign - \
			-i "$(BUNDLE_ID)" \
			-r='designated => identifier "$(BUNDLE_ID)"' \
			--entitlements "$(ENTITLEMENTS)" \
			--options runtime \
			"$(APP_RELEASE)"; \
	else \
		codesign --force --sign "$(SIGN_ID)" \
			-i "$(BUNDLE_ID)" \
			--entitlements "$(ENTITLEMENTS)" \
			--options runtime \
			"$(APP_RELEASE)"; \
	fi
	@codesign --verify --deep --strict "$(APP_RELEASE)"
	@echo "✓ Optimized app bundle ready: $(APP_RELEASE)"

## Distribution build: Developer ID signed, notarized, stapled DMG + Sparkle
## appcast. `make bundle-release` is a local Apple Development build and is
## rejected by Gatekeeper on other Macs. See docs/release-macos.md.
release:
	@VERSION="$(VERSION)" scripts/release/release-macos.sh

## Upload a notarized release to Cloudflare R2 and stage the appcast.
publish:
	@VERSION="$(VERSION)" scripts/release/publish-macos.sh

## Force a clean re-bundle. The stable designated requirement keeps the app's
## development identity consistent across ordinary ad-hoc rebuilds.
bundle-fresh: build
	@rm -f "$(CHECKSUM_FILE)"
	@rm -rf "$(APP_DEBUG)"
	@$(MAKE) bundle

## Launch the properly bundled app (use this instead of 'make run')
run: bundle
	@echo "→ Launching $(APP_NAME)..."
	@pkill -f "Contents/MacOS/MeetingFlow" 2>/dev/null || true
	@for attempt in 1 2 3 4 5 6 7 8 9 10; do \
		pgrep -f "Contents/MacOS/MeetingFlow" >/dev/null 2>&1 || break; \
		sleep 0.1; \
	done
	@/usr/bin/open -n "$(APP_DEBUG)"

## Launch the optimized release bundle.
run-release: bundle-release
	@echo "→ Launching optimized $(APP_NAME)..."
	@pkill -f "Contents/MacOS/MeetingFlow" 2>/dev/null || true
	@sleep 0.3
	@/usr/bin/open -n "$(APP_RELEASE)"

## Reset onboarding (for testing first-launch flow)
reset-onboarding:
	@defaults delete com.meetingflow.app onboardingComplete 2>/dev/null || true
	@defaults delete InterviewAI onboardingComplete 2>/dev/null || true
	@defaults delete com.interviewai.app onboardingComplete 2>/dev/null || true
	@echo "✓ Onboarding reset — next launch will show setup wizard"

## Run with fresh onboarding
run-fresh: bundle reset-onboarding
	@echo "→ Launching with fresh onboarding..."
	@pkill -f "Contents/MacOS/MeetingFlow" 2>/dev/null || true
	@sleep 0.3
	@/usr/bin/open -n "$(APP_DEBUG)"

## Run all tests. Live-API suites skip themselves unless RUN_LIVE_API_TESTS=1.
## Deliberately NOT --parallel: ResponseCacheTests, ComprehensiveAIEvaluationTests
## and NaturalnessValidationTests all drive the on-disk `ResponseCache.shared`
## singleton, so parallel workers race on one cache file and
## `testRemoveDeletesEntry` fails roughly two runs in three. The whole suite
## takes about ten seconds serially, so parallelism buys nothing here.
test:
	@echo "→ Running test suite..."
	@swift test 2>&1

## Deterministic suite for CI and release gates (no external AI/auth calls).
## Identical to `make test` — LiveAPITestGate already excludes the paid suites,
## so no --skip list is maintained here to drift out of date.
test-unit:
	@swift test 2>&1

## Context-layer QA probes: recall, attribution and prompt budget (no API calls)
test-probes:
	@echo "→ Running context QA probes..."
	@cd shared && MEETINGFLOW_QA_PROBES=1 cargo test -p meeting-flow-core --test qa_context_probes 2>&1

## Shared Rust core tests
test-core:
	@cd shared && cargo test -p meeting-flow-core 2>&1

## Offline evaluation-oracle regressions (no API keys or model requests).
test-eval:
	@node --test scripts/qa-eval/tests/*.test.mjs

## Budgeted English smoke. Set QA_JUDGE to a registered model distinct from the primary.
test-ai-smoke:
	@test -n "$(QA_JUDGE)" || (echo "Set QA_JUDGE to a different registered model"; exit 2)
	@node scripts/qa-eval/run.mjs --judge "$(QA_JUDGE)" --max-requests 40 --max-tokens 1000000

## English semantic release evaluation; currency budget is optional via the CLI.
test-ai-release:
	@test -n "$(QA_JUDGE)" || (echo "Set QA_JUDGE to a different registered model"; exit 2)
	@node scripts/qa-eval/run.mjs --tier release --judge "$(QA_JUDGE)" --max-requests 900 --max-tokens 15000000

## Six first-attempt English primary/fallback scenarios through the native app.
test-release-ai:
	@RUN_RELEASE_AI_EVALUATION=1 swift test --filter ReleaseSettingsAIEvaluationTests/testBoundedSettingsAndModelMatrix 2>&1

## Run specific test filter
test-filter:
	@swift test --filter "$(FILTER)" 2>&1

## Run smoke test (quick 3-profile validation)
test-smoke:
	@echo "🔥 Running Smoke Test (3 profiles, ~60s)..."
	@swift test --filter SmokeTest 2>&1

## Run role-specific response tests (E2E, all 6 roles × 4 meeting types)
test-roles:
	@echo "🎭 Running Role×Type Matrix Tests (24 profiles, ~3-5 min)..."
	@RUN_LIVE_API_TESTS=1 swift test --filter RoleSpecificResponseTests 2>&1

## English settings with semantic assertions and verified pair coverage.
test-settings:
	@test -n "$(QA_JUDGE)" || (echo "Set QA_JUDGE to a different registered model"; exit 2)
	@node scripts/qa-eval/run.mjs --suites english-settings --judge "$(QA_JUDGE)" --max-requests 60 --max-tokens 2000000

## Run context relevance tests (multi-turn conversation)
test-context:
	@echo "🔗 Running Context Relevance Tests (~2 min)..."
	@RUN_LIVE_API_TESTS=1 swift test --filter ContextRelevanceTests 2>&1

## Canonical answer-quality smoke gate (legacy live exporters are diagnostic).
test-quality: test-ai-smoke

## Legacy native response exporter (~120 calls); use test-ai-release for semantic acceptance.
test-comprehensive:
	@echo "🧪 Running Comprehensive AI Evaluation Tests (~16-18 min, ~120 API calls)..."
	@RUN_LIVE_API_TESTS=1 swift test --filter ComprehensiveAIEvaluationTests 2>&1

## Run model latency benchmark tests (live API)
test-latency:
	@echo "⚡ Running model latency benchmark tests (all Gemini models)..."
	@RUN_LIVE_API_TESTS=1 swift test --filter ModelLatencyBenchmarkTests 2>&1

## Reset app permissions (e.g., microphone TCC permission if stuck in denied state)
reset-permissions:
	@echo "→ Resetting microphone permission for MeetingFlow..."
	@tccutil reset Microphone com.meetingflow.app 2>/dev/null || \
	tccutil reset Microphone MeetingFlow 2>/dev/null || true
	@echo "✓ Permission reset — relaunch to trigger dialog again"

## Lint with SwiftLint
lint:
	@if command -v swiftlint >/dev/null 2>&1; then \
		swiftlint lint --config .swiftlint.yml; \
	else \
		echo "SwiftLint not installed. Run: brew install swiftlint"; \
	fi

## Auto-fix lint issues
lint-fix:
	@if command -v swiftlint >/dev/null 2>&1; then \
		swiftlint lint --fix --config .swiftlint.yml; \
	else \
		echo "SwiftLint not installed. Run: brew install swiftlint"; \
	fi

## Format with swift-format
format:
	@if command -v swift-format >/dev/null 2>&1; then \
		swift-format format -i -r Sources/ Tests/; \
	else \
		echo "swift-format not installed. Run: brew install swift-format"; \
	fi

## Download Whisper base.en model (required for STT)
download-model: whisper-model
whisper-model:
	@mkdir -p $(MODEL_DIR)
	@if [ -f "$(MODEL_DIR)/$(WHISPER_MODEL)" ]; then \
		echo "✓ Whisper model already present at $(MODEL_DIR)/$(WHISPER_MODEL)"; \
	else \
		echo "→ Downloading $(WHISPER_MODEL) (~75MB)..."; \
		curl -L --progress-bar "$(WHISPER_URL)" -o "$(MODEL_DIR)/$(WHISPER_MODEL)"; \
		echo "✓ Model downloaded to $(MODEL_DIR)/$(WHISPER_MODEL)"; \
	fi

## Remove build artifacts and app bundle
clean:
	@echo "→ Cleaning build directory..."
	@swift package clean
	@rm -rf $(BUILD_DIR)
	@echo "✓ Clean complete (next 'make run' will re-sign → TCC permissions reset)"

## Resolve SPM dependencies
resolve:
	@swift package resolve

## Show all available targets
help:
	@echo ""
	@echo "MeetingFlow — Available Make targets:"
	@echo ""
	@echo "  make run              Build .app bundle and launch (RECOMMENDED)"
	@echo "  make run-fresh        Same + reset onboarding to see setup wizard"
	@echo "  make bundle           Build .app bundle (incremental — preserves permissions)"
	@echo "  make bundle-release   Build optimized, strictly signed .app bundle"
	@echo "  make release VERSION=x.y.z  Notarized DMG for distribution"
	@echo "  make bundle-fresh     Force clean re-bundle (resets TCC permissions)"
	@echo "  make build            Build debug binary only (no bundle)"
	@echo "  make build-release    Build release binary (optimized)"
	@echo "  make run-release      Build and launch optimized release bundle"
	@echo ""
	@echo "  Testing & Quality Assurance:"
	@echo "  make test             Run all unit tests"
	@echo "  make test-unit        Run deterministic tests (no live AI/auth)"
	@echo "  make test-smoke       Run smoke test (quick validation, ~60s)"
	@echo "  make test-roles       Run role×type matrix tests (E2E, ~3-5 min)"
	@echo "  make test-settings    Run settings impact tests (~2 min)"
	@echo "  make test-context     Run context relevance tests (~2 min)"
	@echo "  make test-quality     Run all response quality tests (~5-10 min)"
	@echo "  make test-latency     Run all-model live latency benchmark"
	@echo ""
	@echo "  make reset-onboarding Reset first-launch flag"
	@echo "  make reset-permissions Reset microphone TCC permission"
	@echo "  make whisper-model    Download Whisper base.en model"
	@echo "  make lint             Run SwiftLint"
	@echo "  make lint-fix         Auto-fix lint issues"
	@echo "  make format           Format code with swift-format"
	@echo "  make clean            Remove build artifacts"
	@echo "  make resolve          Resolve SPM dependencies"
	@echo ""
