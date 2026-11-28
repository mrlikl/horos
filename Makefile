.PHONY: Horos binaries clean macos-27-compatibility-check
.DEFAULT_GOAL := Horos

CONFIG ?= Debug
DERIVED_DATA ?= build

# CMake 4 removed compatibility with cmake_minimum_required() < 3.5, still used by some submodules (CharLS, Grok)
export CMAKE_POLICY_VERSION_MINIMUM ?= 3.5

# `make ADHOC=1` signs ad-hoc (local use, CI), for when you're not a member of the project's development team
ifdef ADHOC
SIGNING = CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER=
endif

# Xcode plans the Horos target before the "Unzip Binaries" target runs and fails on
# a fresh clone ("Build input file cannot be found: Binaries/DB_Previous_Models/...").
# Unpacking first makes the first build of a clean checkout (and every CI run) work.
binaries:
	@SRCROOT="$(CURDIR)" sh Horos/Scripts/Horos/Unzip.sh > /dev/null

# xcodebuild runs with a minimal, stable environment: the third-party build scripts
# hash their whole environment to decide whether to rebuild, so terminal or session
# variables would otherwise rebuild every library when you build from another shell.
XCODEBUILD_ENV = env -i HOME="$(HOME)" PATH="$(PATH)" USER="$(USER)" TMPDIR="$(TMPDIR)" LANG=en_US.UTF-8 \
	CMAKE_POLICY_VERSION_MINIMUM="$(CMAKE_POLICY_VERSION_MINIMUM)" $(if $(DEVELOPER_DIR),DEVELOPER_DIR="$(DEVELOPER_DIR)")

Horos: binaries
	$(XCODEBUILD_ENV) xcodebuild -project "Horos.xcodeproj" -scheme Horos -configuration "$(CONFIG)" -derivedDataPath "$(DERIVED_DATA)" $(SIGNING)

clean:
	@rm -rf ./build

macos-27-compatibility-check:
	@./test-data/macos-27-compatibility-check.sh
