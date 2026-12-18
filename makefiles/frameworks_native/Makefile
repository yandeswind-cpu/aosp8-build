# Makefile for AOSP 8.1 part: frameworks/native
# Builds this part via the AOSP build system (mmm), one part at a time.
# Usage: make -C makefiles/frameworks_native AOSP_ROOT=/path/to/aosp

AOSP_ROOT ?= $(CURDIR)/../../aosp
PART := frameworks/native
MODPATH := frameworks/native

.ONESHELL:
.PHONY: build clean
build:
	@echo "Building part: $(PART)"
	cd $(AOSP_ROOT) && bash -c 'source build/envsetup.sh && lunch aosp_x86_64-eng >/dev/null 2>&1 && mmm $(MODPATH)/ -j2' 2>&1 | tee $(PART).build.log
	@echo "Log: $(PART).build.log"

clean:
	rm -f $(PART).build.log
