SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE     := $(CURDIR)
SRC      := $(HERE)/src
WORK     := $(HERE)/.build
OUT      := $(HERE)/NyxClassDump.dylib
LD64_ENV := $(WORK)/ld64.env

# ══════════════════════════════════════════════════════════════════
# Target — zig uses aarch64-ios.X.Y (NOT arm64-iosX.Y)
# ══════════════════════════════════════════════════════════════════
ARCH       := arm64
ZIG_TARGET := aarch64-ios
MIN_IOS    := 14.0
IOS_VER    := 16.5

SDK ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
ZIG ?= $(shell command -v zig 2>/dev/null)

PROJ_C    := main
PROJ_MM   := nyxlog
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

# ══════════════════════════════════════════════════════════════════
# CFLAGS — zig cc uses -target aarch64-ios.14.0
# ══════════════════════════════════════════════════════════════════
CFLAGS_C := -target $(ZIG_TARGET).$(MIN_IOS) \
            -isysroot $(SDK) \
            -isystem $(SDK)/usr/include \
            -F$(SDK)/System/Library/Frameworks \
            -O2 -fvisibility=hidden \
            -I$(SRC) \
            -x objective-c -fno-objc-arc -c

CFLAGS_MM := -target $(ZIG_TARGET).$(MIN_IOS) \
             -isysroot $(SDK) \
             -isystem $(SDK)/usr/include \
             -F$(SDK)/System/Library/Frameworks \
             -O2 -fvisibility=hidden \
             -I$(SRC) \
             -x objective-c++ -fno-objc-arc -c

# ══════════════════════════════════════════════════════════════════
# LDFLAGS — ld64.lld uses -arch arm64 (NOT -target)
# ld64.lld is a Mach-O linker, uses Apple-style flags
# ══════════════════════════════════════════════════════════════════
LDFLAGS := -dylib -arch $(ARCH) \
           -platform_version ios $(MIN_IOS) $(IOS_VER) \
           -undefined dynamic_lookup \
           -install_name @executable_path/Frameworks/NyxClassDump.dylib \
           -adhoc_codesign \
           -x -S

.PHONY: all build clean setup check setup-zig setup-sdk setup-lld

all: setup
	@$(MAKE) build

build: $(OUT)

setup: setup-zig setup-sdk setup-lld
	@echo "[setup] ok"

setup-zig:
	@test -x "$(ZIG)" || { echo "ERROR: zig not found"; exit 1; }
	@echo "[check] zig: $$($(ZIG) version)"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iOS SDK"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS$(IOS_VER).sdk; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: iOS SDK missing"; exit 1; }
	@echo "[check] iOS SDK: $(SDK)"

setup-lld:
	@mkdir -p $(WORK); rm -f $(LD64_ENV); \
	FOUND=""; \
	for c in /usr/lib/llvm-*/bin/ld64.lld /usr/bin/ld64.lld /usr/bin/ld64.lld-*; do \
	    if [ -x "$$c" ] && "$$c" --version >/dev/null 2>&1; then FOUND="$$c"; break; fi; \
	done; \
	[ -n "$$FOUND" ] || { echo "ERROR: no ld64.lld found"; exit 1; }; \
	echo "export LLD_BIN=\"$$FOUND\"" >> $(LD64_ENV); \
	. $(LD64_ENV) && "$$LLD_BIN" --version | head -1

check: setup
	@printf "zig     : "; $(ZIG) version
	@printf "iOS SDK : "; [ -d "$(SDK)" ] && echo ok || echo MISSING
	@printf "lld     : "; . $(LD64_ENV) 2>/dev/null && echo "$$LLD_BIN" || echo MISSING
	@printf "target  : "; echo "$(ZIG_TARGET).$(MIN_IOS)"
	@printf "src/.m  : "; ls $(SRC)/*.m 2>/dev/null | wc -l
	@printf "src/.mm : "; ls $(SRC)/*.mm 2>/dev/null | wc -l

$(WORK):
	@mkdir -p $(WORK)

$(WORK)/%.o: $(SRC)/%.m | setup-zig setup-sdk $(WORK)
	@printf "[cc] %-12s " "$*.m"
	@$(ZIG) cc $(CFLAGS_C) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.mm | setup-zig setup-sdk $(WORK)
	@printf "[cc] %-12s " "$*.mm"
	@$(ZIG) c++ $(CFLAGS_MM) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(OUT): $(PROJ_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)  [$(ARCH)]"
	@echo "═══════════════════════════════════════════════════════════"
	@test -f $(LD64_ENV) || { echo "ERROR: lld missing"; exit 1; }
	@rm -f $@
	@. $(LD64_ENV) && "$$LLD_BIN" $(LDFLAGS) -o $@ $(PROJ_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -30 $(WORK)/link.err; exit 1; }
	@file $@
	@lipo -archs $@ 2>/dev/null || true
	@ls -lh $@
	@echo "✓ built with ad-hoc signature"

clean:
	@rm -rf $(WORK) $(OUT)
