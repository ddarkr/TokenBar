# Build order matters: the Rust staticlib must exist before swift build links.
# Run from the repo root (the archive path in Package.swift is relative).
# Xcode 27's swiftbuild engine records SDK 14 in LC_BUILD_VERSION, disabling
# native Liquid Glass. The native engine preserves SDK 27 and deployment 14.

.PHONY: all rust build release bundle run clean check-docs selftest selftest-bundled

all: build

check-docs:
	python3 scripts/check_knowledge.py --self-test
	python3 scripts/check_knowledge.py

rust:
	cargo build --release

build: rust
	@$(call relink_if_stale,debug)
	@$(call rebuild_if_header_stale,debug)
	swift build --build-system native
	@$(call sync_localizations,debug)

# Depends on `build`, not `rust`: the localization sync copies into
# .build/debug, which only SwiftPM creates. Running it before a build fails on a
# fresh or freshly cleaned checkout.
run: build
	swift run --build-system native TokenBar

# Several assertions compare against English UI copy, so the language is
# pinned here rather than inherited from the developer's Mac.
selftest: build
	swift run --build-system native TokenBar --selftest -AppleLanguages "(en)"

# Test the release executable with its shipping app name and resources.
# Use a separate defaults domain locally: the tests write to UserDefaults.
# CI passes SELFTEST_BUNDLE_ID= to exercise the shipping identifier on an
# ephemeral runner. Debug-only assertions still require `make selftest`.
SELFTEST_BUNDLE_ID ?= com.nyanako.tokenbar.selftest
selftest-bundled:
	BUNDLE_ID=$(SELFTEST_BUNDLE_ID) OUT_DIR=dist/selftest scripts/bundle.sh
	dist/selftest/TokenBar.app/Contents/MacOS/TokenBar --selftest -AppleLanguages "(en)"

clean:
	cargo clean
	swift package clean

# scripts/bundle.sh uses the same relink guards even when invoked directly by CI.
release: rust
	@$(call relink_if_stale,release)
	@$(call rebuild_if_header_stale,release)
	swift build --build-system native -c release

bundle:
	scripts/bundle.sh

# SwiftPM does not track the Rust staticlib as a dependency: with no Swift
# source changes it reuses the cached executable and silently ships stale
# Rust code. Drop the executable whenever the staticlib is newer.
define relink_if_stale
	if [ target/release/libtb_core_ffi.a -nt .build/$(1)/TokenBar ]; then \
		rm -f .build/$(1)/TokenBar; \
	fi
endef

# The same blind spot one level down: SwiftPM caches the CTB Clang module, so a
# header-only edit can compile against the previous declarations. That makes the
# ABI-seam selftest pass against a ctb.h which no longer matches the built
# symbol, until some unrelated Swift edit forces a recompile. Dropping the
# module cache alone is not enough — with no Swift source change SwiftPM never
# recompiles the importing target at all, so the old object keeps the old call
# and links fine. Drop the importing targets' build products too.
define rebuild_if_header_stale
	if [ Sources/CTB/include/ctb.h -nt .build/$(1)/TokenBar ]; then \
		rm -rf .build/*/$(1)/ModuleCache .build/*/$(1)/TokenBarCore.build \
			.build/*/$(1)/TokenBar.build .build/$(1)/TokenBar; \
	fi
endef

# Translations are read from Bundle.main, which for a bare `swift run` is the
# directory holding the executable — not the SwiftPM resource bundle. Copying
# them next to the binary is what makes a dev run show the same strings the
# .app does. `scripts/bundle.sh` installs the same .lproj into the real app.
define sync_localizations
	cp -R Sources/TokenBar/Resources/Localizations/*.lproj .build/$(1)/
endef
