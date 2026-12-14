SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE     := $(CURDIR)
SRC      := $(HERE)/src
WORK     := $(HERE)/.build
OUT      := $(HERE)/NyxClassDump.dylib
LD64_ENV := $(WORK)/ld64.env

ARCH    := arm64
TARGET  := arm64-ios
MIN_IOS := 14.0
IOS_VER := 16.5

SDK ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
ZIG ?= $(shell command -v zig 2>/dev/null)

PROJ_MM   := main nyxlog
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_MM)))

CFLAGS_MM := -target $(TARGET)$(MIN_IOS) \
             -arch $(ARCH) \
             -isysroot $(SDK) \
             -isystem $(SDK)/usr/include \
             -F$(SDK)/System/Library/Frameworks \
             -O2 -fvisibility=hidden \
             -I$(SRC) \
             -x objective-c++ -fno-objc-arc -c

LDFLAGS := -dylib -arch $(ARCH) \
           -platform_version ios $(MIN_IOS) $(IOS_VER) \
           -undefined dynamic_lookup \
           -install_name @executable_path/Frameworks/NyxClassDump.dylib \
           -x -S

.PHONY: all build clean setup check sign setup-zig setup-sdk setup-lld

all: setup
	@$(MAKE) build

build: $(OUT) sign

setup: setup-zig setup-sdk setup-lld
	@echo "[setup] ok"

setup-zig:
	@test -x "$(ZIG)" || { echo "ERROR: zig not found"; exit 1; }
	@echo "[check] zig: $$($(ZIG) version)"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS$(IOS_VER).sdk; \
	fi
	@echo "[check] iOS SDK: $(SDK)"

setup-lld:
	@mkdir -p $(WORK); rm -f $(LD64_ENV) $(WORK)/ld64.lld; \
	FOUND=""; \
	for c in /usr/lib/llvm-*/bin/ld64.lld /usr/bin/ld64.lld /usr/bin/ld64.lld-*; do \
	    if [ -x "$$c" ] && "$$c" --version >/dev/null 2>&1; then FOUND="$$c"; break; fi; \
	done; \
	if [ -z "$$FOUND" ]; then \
	    for d in /usr/lib/llvm-*/bin/lld /usr/bin/lld /usr/bin/lld-[0-9]*; do \
	        [ -x "$$d" ] || continue; \
	        ln -sf "$$d" $(WORK)/ld64.lld; \
	        if $(WORK)/ld64.lld --version >/dev/null 2>&1; then FOUND="$(WORK)/ld64.lld"; break; fi; \
	    done; \
	fi; \
	[ -n "$$FOUND" ] || { echo "ERROR: lld not found"; exit 1; }; \
	echo "export LLD_BIN=\"$$FOUND\"" >> $(LD64_ENV)

check: setup
	@printf "zig     : "; $(ZIG) version
	@printf "iOS SDK : "; [ -d "$(SDK)" ] && echo ok || echo MISSING
	@printf "lld     : "; . $(LD64_ENV) 2>/dev/null && echo "$$LLD_BIN" || echo MISSING

$(WORK):
	@mkdir -p $(WORK)

$(WORK)/%.o: $(SRC)/%.mm | setup-zig setup-sdk $(WORK)
	@printf "[cc] %-12s " "$*.mm"
	@$(ZIG) c++ $(CFLAGS_MM) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(OUT): $(PROJ_OBJS) | setup-lld
	@echo "LINK $(notdir $@)"
	@test -f $(LD64_ENV) || { echo "ERROR: lld missing"; exit 1; }
	@rm -f $@
	@. $(LD64_ENV) && "$$LLD_BIN" $(LDFLAGS) -o $@ $(PROJ_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -30 $(WORK)/link.err; exit 1; }
	@file $@
	@ls -lh $@

sign: $(OUT)
	@if [ -f "$(HERE)/entitlements.plist" ]; then \
	    ldid -S"$(HERE)/entitlements.plist" $(OUT); \
	else \
	    ldid -S $(OUT); \
	fi
	@echo "[sign] ok"

clean:
	@rm -rf $(WORK) $(OUT)
