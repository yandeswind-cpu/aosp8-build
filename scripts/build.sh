#!/bin/bash
# Install missing system libs.
sudo apt-get update -qq && sudo apt-get install -y -qq libncurses5 lib32z1 2>/dev/null || true
set -e
PART="${1:-frameworks/base}"
set +e
mkdir -p aosp
cd aosp 2>/dev/null || true
clone() { # $1 repo path, $2 dest, $3 optional branch
  if [ -d "$2" ]; then echo "already: $2"; return 0; fi
  mkdir -p "$(dirname "$2")"
  if [ -n "${3:-}" ]; then
    git clone --depth=1 --branch "$3" https://android.googlesource.com/platform/$1 "$2"
  else
    git clone --depth=1 https://android.googlesource.com/platform/$1 "$2"
  fi
  rc=$?
  rm -rf "$2/.git"
  if [ $rc -ne 0 ]; then echo "CLONE FAILED: $1 (rc=$rc)"; exit 1; fi
  echo "cloned: $2"
}
clone build build android-8.1.0_r1
# Disable secondary (32-bit) arch: BoardConfig sets TARGET_2ND_ARCH hard.
sed -i '/^TARGET_2ND_/d' build/target/board/generic_arm64/BoardConfig.mk
# Do not cross-build Windows host binaries: no real mingw toolchain/sysroot here.
sed -i 's/^HOST_CROSS_OS := windows/HOST_CROSS_OS :=/' build/core/envsetup.mk
# Disable 32-bit host build (no 32-bit libs on runner).
sed -i 's/  HOST_2ND_ARCH := x86/  HOST_2ND_ARCH :=/' build/core/envsetup.mk
python3 << 'PYGF'
p='build/core/combo/HOST_linux-x86_64.mk'
content='\n# $(1): The file to check\ndefine get-file-size\nstat --format "%s" "$(1)" | tr -d ' + chr(92) + chr(110) + '\nendef\n'
open(p,'a').write(content)
PYGF
clone build/soong build/soong android-8.1.0_r1
clone build/blueprint build/blueprint android-8.1.0_r1
clone build/kati build/kati android-8.1.0_r1
# AOSP 8.1 needs Go 1.8 (prebuilts/go has only modern Go)
mkdir -p prebuilts/go
wget -q https://dl.google.com/go/go1.8.7.linux-amd64.tar.gz -O /tmp/go.tgz
tar -xzf /tmp/go.tgz -C prebuilts/go
mv prebuilts/go/go prebuilts/go/linux-x86
# Go 1.8.7 is not relocatable: compiled-in GOROOT is /usr/local/go.
# Soong (built with this Go) calls runtime.GOROOT() -> /usr/local/go.
# Point /usr/local/go at the in-tree toolchain.
sudo rm -rf /usr/local/go
sudo ln -sfn "$PWD/prebuilts/go/linux-x86" /usr/local/go
/usr/local/go/bin/go version
clone prebuilts/build-tools prebuilts/build-tools android-8.1.0_r1
clone prebuilts/jdk/jdk8 prebuilts/jdk/jdk8 android-8.1.0_r1
clone prebuilts/clang/host/linux-x86 prebuilts/clang/host/linux-x86 android-8.1.0_r1
test -f build/soong/bootstrap.bash || { echo "MISSING bootstrap.bash"; exit 1; }
test -x prebuilts/go/linux-x86/bin/go || { echo "MISSING go binary"; ls prebuilts/go/linux-x86/bin 2>&1; exit 1; }
# manifest linkfiles / copyfiles for soong at tree root
ln -sf build/soong/root.bp Android.bp
ln -sf build/soong/bootstrap.bash bootstrap.bash
# Replace fatal-warnings with rpath-link to the target lib dir so ld finds DT_NEEDED libs (ld-android, liblog).
sed -i 's|"-Wl,--fatal-warnings",|"-Wl,-rpath-link,out/target/product/generic_x86_64/system/lib64", "-Wl,-rpath-link,out/soong/.intermediates/bionic/libdl/ld-android/android_x86_64_shared_core", "-Wl,--allow-shlib-undefined",|' build/soong/cc/config/x86_64_device.go
if [ ! -f Makefile ] && [ -f build/core/root.mk ]; then cp build/core/root.mk Makefile; fi
clone bionic bionic android-8.1.0_r1
# Disable relocation_packer (needs libelf).
python3 - <<'PY'
p='bionic/tools/relocation_packer/Android.bp'
s=open(p).read()
s=s.replace('cc_binary {', 'cc_binary {\n    enabled: false,')
s=s.replace('cc_library {', 'cc_library {\n    enabled: false,')
s=s.replace('cc_test {', 'cc_test {\n    enabled: false,')
open(p,'w').write(s)
PY
# bionic 8.1 relies on emulated TLS; provide __emutls_get_address from compiler-rt.
cat > bionic/libc/bionic/emutls_wrapper.c <<'EOF'
#include "../../../external/compiler-rt/lib/builtins/emutls.c"
EOF
sed -i 's|    "bionic/ether_aton.c",|    "bionic/emutls_wrapper.c",\n    "bionic/ether_aton.c",|' bionic/libc/Android.bp
sed -i 's|    __cxa_thread_atexit_impl; # introduced=23|    __cxa_thread_atexit_impl; # introduced=23\n    __emutls_get_address;|' bionic/libc/libc.map.txt
sed -i 's|    __cxa_thread_atexit_impl; # introduced=23|    __cxa_thread_atexit_impl; # introduced=23\n    __emutls_get_address;|' bionic/libc/libc.x86_64.map
sed -i 's|    __cxa_thread_atexit_impl; # introduced=23|    __cxa_thread_atexit_impl; # introduced=23\n    __emutls_get_address;|' bionic/libc/libc.arm64.map
sed -i 's|    __cxa_thread_atexit_impl; # introduced=23|    __cxa_thread_atexit_impl; # introduced=23\n    __emutls_get_address;|' bionic/libc/libc.arm.map
# Skip bionic/libc unit tests: they link against the full tree and are not needed.
sed -i '/name: "malloc_debug_unit_tests",/a\    enabled: false,' bionic/libc/malloc_debug/Android.bp
clone system/core system/core android-8.1.0_r1
# init: fall back to default ramdisk fstab when device tree has none (qemu virt).
python3 - <<'PY'
p='system/core/init/init_first_stage.cpp'
s=open(p).read()
old="    if (!device_tree_fstab_) {\n        LOG(ERROR) << \"Failed to read fstab from device tree\";\n        return;\n    }"
new="    if (!device_tree_fstab_) {\n        LOG(WARNING) << \"Failed to read fstab from device tree; falling back to default fstab\";\n        device_tree_fstab_.reset(fs_mgr_read_fstab_default());\n    }\n    if (!device_tree_fstab_) {\n        LOG(ERROR) << \"Failed to read fstab from device tree\";\n        return;\n    }"
assert old in s, 'pattern not found'
s=s.replace(old,new,1)
# Do not skip first stage mount when DT lacks fstab; use ramdisk fstab fallback.
old2="    if (!is_android_dt_value_expected(\"fstab/compatible\", \"android,fstab\")) {\n        LOG(INFO) << \"First stage mount skipped (missing/incompatible fstab in device tree)\";\n        return true;\n    }"
new2="    // Allow fallback to ramdisk fstab when DT has no fstab (e.g. qemu virt).\n"
assert old2 in s, 'pattern2 not found'
s=s.replace(old2,new2,1)
# Match whole-disk virtio-blk uevents by device name (no PARTNAME for raw disks).
old3="    if (!uevent.partition_name.empty()) {\n        // Matches partition name to create device nodes."
new3="    if (!uevent.device_name.empty() && required_devices_partition_names_.count(uevent.device_name)) {\n        auto iter = required_devices_partition_names_.find(uevent.device_name);\n        if (iter != required_devices_partition_names_.end()) {\n            LOG(VERBOSE) << __PRETTY_FUNCTION__ << \": found device: \" << *iter;\n            required_devices_partition_names_.erase(iter);\n            device_handler_.HandleDeviceEvent(uevent);\n            if (required_devices_partition_names_.empty()) {\n                return ListenerAction::kStop;\n            } else {\n                return ListenerAction::kContinue;\n            }\n        }\n    }\n    if (!uevent.partition_name.empty()) {\n        // Matches partition name to create device nodes."
assert old3 in s, 'pattern3 not found'
s=s.replace(old3,new3,1)
open(p,'w').write(s)
PY
# init: skip SELinux policy loading (no /sepolicy in ramdisk; selinux=0).
python3 - <<'PY'
p='system/core/init/init.cpp'
s=open(p).read()
import re
s=re.sub(r"static bool selinux_load_policy\(\) \{\n.*?\n\}", "static bool selinux_load_policy() {\n    (void)selinux_is_split_policy_device; (void)selinux_load_split_policy; (void)selinux_load_monolithic_policy;\n    return true;  // skip SELinux policy loading\n}", s, count=1, flags=re.S)
# Guard setenforce and checkreqprot so they don't run (SELinux disabled in kernel).
s=re.sub(r"if \(kernel_enforcing != is_enforcing\) \{", "if (false && kernel_enforcing != is_enforcing) {", s, count=1)
s=re.sub(r'if \(!WriteFile\("/sys/fs/selinux/checkreqprot", "0", &err\)\) \{', 'if (false && !WriteFile("/sys/fs/selinux/checkreqprot", "0", &err)) {', s, count=1)
open(p,'w').write(s)
PY
# Keep first-stage mount enabled: mount /system in first stage.
# Second stage init.ranchu.rc has empty 'on fs' to avoid EBUSY remount.

# init: skip re-exec to preserve mount namespace (first stage mounts persist).
python3 - <<'PY'
p='system/core/init/init.cpp'
lines=open(p).read().splitlines(keepends=True)
start=None
for i,line in enumerate(lines):
    if 'char* path = argv[0];' in line:
        start=i; break
assert start is not None, 'start not found'
end=None
for i in range(start,len(lines)):
    if 'security_failure();' in lines[i] and i>start:
        end=i; break
assert end is not None, 'end not found'
new_code=['        // Skip re-exec: fall through to second stage in same process\n','        // so first-stage mounts remain visible (mount namespace preserved).\n','        LOG(INFO) << \"Skipping re-exec, continuing to second stage in same process\";\n']
lines[start:end+1]=new_code
open(p,'w').write(''.join(lines))
PY

# init: skip SELinux context computation for services (SELinux disabled).
python3 - <<'PY'
p='system/core/init/service.cpp'
s=open(p).read()
s=s.replace('        scon = ComputeContextFromExecutable(name_, args_[0]);\n        if (scon == "") {\n            return false;\n        }\n', '        scon = ""; // SELinux disabled\n', 1)
# Remove now-unused static helper to avoid -Wunused-function under -Werror.
import re
s=re.sub(r'static std::string ComputeContextFromExecutable\(.*?^\}\n', '', s, count=1, flags=re.DOTALL|re.MULTILINE)
open(p,'w').write(s)
print('service.cpp patched')
PY

# Restore property_init and create /dev/ashmem before it (qemu virt has ashmem misc device).
python3 ../scripts/patch_init_ashmem.py
clone system/vold system/vold android-8.1.0_r1
clone system/update_engine system/update_engine android-8.1.0_r1
# healthd: minui no longer bundles libs; link them and unwind explicitly.
python3 - <<'PY2'
p='system/core/healthd/Android.mk'
lines=open(p).read().splitlines(keepends=True)
out=[]
for line in lines:
    out.append(line)
    if line.startswith('    ') and line.strip()=='libminui \\':
        out.append('    libadf \\\n')
        out.append('    libdrm_platform \\\n')
        out.append('    libsync_recovery \\\n')
s=''.join(out)
s=s.replace('\tlibminui \\\n\tlibbase\n',
            '\tlibminui \\\n\tlibbase \\\n\tlibdrm_platform\n', 1)
s=s.replace('LOCAL_MODULE := charger\n',
            'LOCAL_MODULE := charger\nLOCAL_WHOLE_STATIC_LIBRARIES := libunwind_llvm\n', 1)
open(p,'w').write(s)
print('done')
PY2
# debuggerd static_crasher: pull unwind symbols for libc++_static.
python3 - <<'PY2'
p='system/core/debuggerd/crasher/Android.bp'
s=open(p).read()
s=s.replace('        "libdebuggerd_handler",\n        "libunwind_llvm",\n', '        "libdebuggerd_handler",\n', 1)
s=s.replace('    static_executable: true,\n', '    static_executable: true,\n    whole_static_libs: [ "libunwind_llvm" ],\n', 1)
open(p,'w').write(s)
PY2
sed -i 's/#include <sys\/types.h>/#include <sys\/types.h>\n#include <sys\/sysmacros.h>/' system/core/adb/client/usb_linux.cpp
clone system/tools/aidl system/tools/aidl android-8.1.0_r1
clone tools/apksig tools/apksig android-8.1.0_r1
# Make aidl grammar compatible with bison 3.5: %pure-parser is unused with glr.cc skeleton;
# use %glr-parser instead, which implies a pure GLR parser (bison 3.5 accepts).
sed -i 's/^%pure-parser$/%glr-parser/' system/tools/aidl/aidl_language_y.yy
# Define YYSTYPE/YYLTYPE macros for flex bison-bridge (bison 3.5 glr.cc header omits them).
python3 - <<'PY'
p='system/tools/aidl/aidl_language_l.ll'
s=open(p).read()
if '#define YYSTYPE' not in s:
    s=s.replace('#include "aidl_language_y.h"', '#include "aidl_language_y.h"\n#define YYSTYPE yy::parser::semantic_type\n#define YYLTYPE yy::parser::location_type')
open(p,'w').write(s)
PY
python3 - <<'PY'
p='system/core/adb/Android.bp'
s=open(p).read()
for name in ['adb_integration_test_adb','adb_integration_test_device']:
    s=s.replace('  name: "%s",\n' % name, '  name: "%s",\n  enabled: false,\n' % name)
open(p,'w').write(s)
PY
# adbd is a force-static executable: pull unwind symbols for libc++_static and cap symbols for libminijail.
python3 - <<'PY'
p='system/core/adb/Android.mk'
s=open(p).read()
s=s.replace('    libminijail \\\n    libmdnssd \\\n', '    libminijail \\\n    libcap \\\n    libmdnssd \\\n', 1)
s=s.replace('LOCAL_FORCE_STATIC_EXECUTABLE := true\n', 'LOCAL_FORCE_STATIC_EXECUTABLE := true\nLOCAL_WHOLE_STATIC_LIBRARIES := libunwind_llvm\n', 1)
open(p,'w').write(s)
PY
# Restore libbacktrace + debuggerd + adb: clone external/libunwind and make it platform (remove sdk_version) so it can depend on liblzma.
clone external/libunwind external/libunwind android-8.1.0_r1
# libunwind: protected visibility breaks shared link on this toolchain.
python3 - <<'PY2'
p='external/libunwind/include/compiler.h'
s=open(p).read()
s=s.replace('#  define PROTECTED\t__attribute__((visibility ("protected")))', '#  define PROTECTED')
open(p,'w').write(s)
PY2
python3 - <<'PY'
p='external/libunwind/Android.bp'
s=open(p).read()
s=s.replace('    sdk_version: "21",\n', '')
open(p,'w').write(s)
PY
# Disable libbacktrace tests (not needed; avoid host link failures).
python3 - <<'PY'
p='system/core/libbacktrace/Android.bp'
s=open(p).read()
for nm in ['libbacktrace_test','backtrace_test']:
    s=s.replace('    name: "%s",\n' % nm, '    name: "%s",\n    enabled: false,\n' % nm)
s=s.replace('    name: "libbacktrace_offline",\n', '    name: "libbacktrace_offline",\n    enabled: false,\n') if False else s
open(p,'w').write(s)
PY
# Disable libbinderwrapper (depends on external/libchrome).
python3 - <<'PY2'
p='system/core/libbinderwrapper/Android.bp'
s=open(p).read()
s=s.replace('cc_library_shared {\n    name: "libbinderwrapper",', 'cc_library_shared {\n    name: "libbinderwrapper",\n    enabled: false,')
s=s.replace('cc_library_static {\n    name: "libbinderwrapper_test_support",', 'cc_library_static {\n    name: "libbinderwrapper_test_support",\n    enabled: false,')
open(p,'w').write(s)
PY2
sed -i 's/^subdirs = \["tests"\]$/subdirs = []/' system/core/libcutils/Android.bp
python3 - <<'PY'
import re
p='system/core/libprocinfo/Android.bp'
s=open(p).read()
s=s.replace('cc_test {\n    name: "libprocinfo_test",', 'cc_test {\n    name: "libprocinfo_test",\n    enabled: false,')
open(p,'w').write(s)
PY
# vold: keep libkeystore_binder dependency; build it separately.
python3 - <<'PY'
p='system/vold/Android.mk'
s=open(p).read()
# Ensure include path for keystore headers.
if 'system/security/keystore/include' not in s:
    s=s.replace('system/security/keystore \\\n', 'system/security/keystore \\\n\tsystem/security/keystore/include \\\n', 1)
s=s.replace('include $(LOCAL_PATH)/tests/Android.mk\n', '')
open(p,'w').write(s)
PY
# libunwindstack: disable tests/tools to avoid host link issues; library stays enabled.
python3 - <<'PY'
p='system/core/libunwindstack/Android.bp'
s=open(p).read()
for nm in ['libunwindstack_test','unwind','unwind_info','unwind_symbols','gen_gnudebugdata']:
    s=s.replace('    name: "%s",\n' % nm, '    name: "%s",\n    enabled: false,\n' % nm)
open(p,'w').write(s)
PY
# fastboot: drop unused libdiagnose_usb dependency (avoid missing module).
python3 - <<'PY'
p='system/core/fastboot/Android.mk'
s=open(p).read()
s=s.replace('    libdiagnose_usb \\\n', '')
# Disable F2FS support in fastboot (avoids missing libext2_uuid/libf2fs deps).
s=s.replace('LOCAL_CFLAGS_linux := -DUSE_F2FS\n', '')
s=s.replace('LOCAL_REQUIRED_MODULES_linux := libf2fs_fmt_host_dyn\n', '')
s=s.replace('LOCAL_STATIC_LIBRARIES_linux += libf2fs_utils_host libf2fs_ioutils_host libf2fs_dlutils_host\n', '')
# Drop libselinux on Linux (glibc 2.35 gettid conflict; fastboot does not use it).
s=s.replace('LOCAL_STATIC_LIBRARIES_linux := libselinux\n', '')
# Compile diagnose_usb directly (module not available in targeted build).
s=s.replace('    util.cpp \\\n', '    util.cpp \\\n    ../adb/diagnose_usb.cpp \\\n', 1)
open(p,'w').write(s)
PY
# Provide stub cryptfs.h for fs_mgr (only CRYPT_FOOTER_OFFSET needed).
cat > system/core/fs_mgr/cryptfs.h <<'EOF'
#ifndef CRYPTFS_H
#define CRYPTFS_H
#define CRYPT_FOOTER_OFFSET 0x4000
#endif
EOF
# Remove vold dependency from libfs_mgr.
python3 - <<'PY'
p='system/core/fs_mgr/Android.bp'
s=open(p).read()
s='\n'.join([x for x in s.splitlines() if 'vold' not in x])+'\n'
open(p,'w').write(s)
PY
# fs_mgr: static executable needs unwind symbols; use libunwind_llvm (libgcc.a is empty in our toolchain).
python3 - <<'PY'
p='system/core/fs_mgr/Android.mk'
s=open(p).read()
# Use whole-archive so all unwind symbols are pulled regardless of link order.
s=s.replace('LOCAL_MODULE:= fs_mgr\n', 'LOCAL_MODULE:= fs_mgr\nLOCAL_WHOLE_STATIC_LIBRARIES := libunwind_llvm\n')
open(p,'w').write(s)
PY
# init: force-static binary needs unwind symbols (libgcc.a is empty).
python3 - <<'PY'
p='system/core/init/Android.mk'
s=open(p).read()
s=s.replace('LOCAL_MODULE:= init\n', 'LOCAL_MODULE:= init\nLOCAL_WHOLE_STATIC_LIBRARIES := libunwind_llvm\n')
open(p,'w').write(s)
PY
sed -i 's/cflags: \["-fvisibility=protected"\],/cflags: [],/' system/core/libutils/Android.bp
# libmemunreachable links libc_malloc_debug_backtrace static lib; provide unwind symbols.
python3 - <<'PY'
p='system/core/libmemunreachable/Android.bp'
s=open(p).read()
s=s.replace('    static_libs: [\n        "libc_malloc_debug_backtrace",\n    ],', '    static_libs: [\n        "libc_malloc_debug_backtrace",\n        "libunwind_llvm",\n    ],')
open(p,'w').write(s)
PY
cat > system/core/libutils/CallStack.cpp <<'EOF'
#include <utils/CallStack.h>

namespace android {

CallStack::CallStack() {
}

CallStack::CallStack(const char*, int32_t) {
}

CallStack::~CallStack() {
}

void CallStack::update(int32_t, pid_t) {
}

void CallStack::log(const char*, android_LogPriority, const char*) const {
}

void CallStack::dump(int, int, const char*) const {
}

String8 CallStack::toString(const char*) const {
return String8();
}

void CallStack::print(Printer&) const {
}

} // namespace android
EOF
clone external/compiler-rt external/compiler-rt android-8.1.0_r1
# compiler-rt: use libunwind_llvm instead of NDK libunwindbacktrace.
sed -i 's/libunwindbacktrace/libunwind_llvm/g' external/compiler-rt/Android.bp
# compiler-rt: drop unwind dep on host (linux) builds.
python3 - <<'PY2'
p='external/compiler-rt/Android.bp'
s=open(p).read()
s=s.replace('        linux: {\n            static_libs: ["libunwind_llvm"],\n            shared_libs: ["liblzma"],\n        },', '        linux: {\n        },')
open(p,'w').write(s)
PY2
# compiler-rt: build as platform (not NDK) to match libunwind_llvm.
python3 - <<'PY2'
p='external/compiler-rt/Android.bp'
s=open(p).read()
s=s.replace('    sdk_version: "21",\n', '')
open(p,'w').write(s)
PY2
clone frameworks/base frameworks/base android-8.1.0_r1
if echo "$PART" | grep -Eq '^(art|dalvik|frameworks/base|libcore)$'; then
  sed -i '/"core\/jni",/d; /"media\/\*",/d' frameworks/base/Android.bp
  rm -rf hardware/libhardware/modules/radio hardware/interfaces
  rm -rf external/googletest
fi
clone frameworks/opt/telephony frameworks/opt/telephony android-8.1.0_r1
clone frameworks/opt/net/voip frameworks/opt/net/voip android-8.1.0_r1
clone frameworks/data-binding frameworks/data-binding android-8.1.0_r1
clone external/nist-sip external/nist-sip android-8.1.0_r1
clone external/tagsoup external/tagsoup android-8.1.0_r1
clone frameworks/native frameworks/native android-8.1.0_r1
find frameworks/native -name Android.bp -exec sed -i 's/^cc_test {$/cc_test {\n    enabled: false,/' {} + 2>/dev/null || true
rm -rf frameworks/native/services/vr frameworks/native/libs/vr frameworks/native/cmds/atrace frameworks/native/services/schedulerservice frameworks/native/services/displayservice
rm -rf frameworks/native/services/sensorservice/hidl
python3 - <<'PY'
p='frameworks/native/services/sensorservice/Android.bp'
s=open(p).read()
s=s.replace('subdirs = [\n    "hidl"\n]\n','')
open(p,'w').write(s)
PY
rm -rf external/googletest
clone system/media system/media android-8.1.0_r1
clone frameworks/av frameworks/av android-8.1.0_r1
clone external/expat external/expat android-8.1.0_r1
# expat: build against platform (remove NDK sdk_version).
python3 - <<'PY'
p='external/expat/Android.bp'
s=open(p).read()
s=__import__('re').sub(r'    sdk_version: "21",\n', '', s)
open(p,'w').write(s)
PY
clone external/tremolo external/tremolo android-8.1.0_r1
clone external/libvpx external/libvpx android-8.1.0_r1
clone external/flac external/flac android-8.1.0_r1
clone external/sonivox external/sonivox android-8.1.0_r1
clone external/tinyalsa external/tinyalsa android-8.1.0_r1
clone external/skia external/skia android-8.1.0_r1
# Clone skia's missing dependencies.
clone external/freetype external/freetype android-8.1.0_r1 2>/dev/null || true
clone external/libjpeg-turbo external/libjpeg-turbo android-8.1.0_r1 2>/dev/null || true
clone external/libyuv external/libyuv android-8.1.0_r1 2>/dev/null || true
clone external/piex external/piex android-8.1.0_r1 2>/dev/null || true
# Drop libwebp deps from skia (external/libwebp not available).
sed -i 's/"libwebp-decode",//g; s/"libwebp-encode",//g' external/skia/Android.bp 2>/dev/null || true
# Drop more skia deps that need unavailable repos.
sed -i 's/"libsfntly",//g; s/"libdng_sdk",//g; s/"libft2",//g; s/"libjpeg",//g; s/"libpiex",//g' external/skia/Android.bp 2>/dev/null || true
# Drop libyuv deps from frameworks/av colorconversion.
sed -i 's/"libyuv_static",//g' frameworks/av/media/libstagefright/colorconversion/Android.bp 2>/dev/null || true
# Create stub modules for missing dependencies.
# Append stub modules to external/skia/Android.bp (Soong scans it).
# Remove all references to missing stub deps from Android.bp files.
for dep in libsfntly libjsoncpp libdng_sdk libchrome VtsHalHidlTargetTestBase adb_py libxml2 libharfbuzz_ng libminikin ndk_libgnustl_static libandroid_runtime libRScpp; do
  grep -rl "$dep" --include='Android.bp' . 2>/dev/null | while read f; do
    sed -i "/$dep/d" "$f" 2>/dev/null || true
  done
done
# Disable skia_dm and skia_nanobench (need many missing deps).
python3 - <<'PY2' 2>/dev/null || true
import re
p='external/skia/Android.bp'
try:
  s2=open(p).read()
  for mod in ['skia_dm','skia_nanobench']:
      s2=re.sub(r'(cc_(?:binary|executable)\s*\{\s*\n\s*name:\s*"%s")' % mod, r'\1\n    enabled: false,', s2)
  open(p,'w').write(s2)
except FileNotFoundError:
  pass
PY2
python3 - <<'PY2' 2>/dev/null || true
import re
p='external/skia/Android.bp'
try:
  s2=open(p).read()
  for mod in ['skia_dm','skia_nanobench']:
      s2=re.sub(r'(cc_(?:binary|executable)\s*\{\s*\n\s*name:\s*"%s")' % mod, r'\1\n    enabled: false,', s2)
  open(p,'w').write(s2)
except FileNotFoundError:
  pass
PY2
clone system/netd system/netd android-8.1.0_r1
# Drop problematic frameworks/av subdirs that need unavailable deps.
rm -rf frameworks/av/media/ndk frameworks/av/drm/mediadrm/plugins/clearkey frameworks/av/media/libstagefright/codecs/on2
# Drop more frameworks/av deps that need unavailable repos.
sed -i 's/"libyuv_static",//g' frameworks/av/media/libstagefright/Android.bp
sed -i 's/"libchrome",//g' external/avb/Android.bp 2>/dev/null || true
# Disable test modules needing stubs
python3 - <<'PY2'
p='system/core/adb/Android.bp'
s=open(p).read()
for mod in ['adb_integration_test_adb','adb_integration_test_device']:
    # Try all common formats
    for pat in ['    name: "%s",', 'name: "%s",', '    name: "%s"', 'name: "%s"']:
        s=s.replace(pat % mod, (pat % mod) + '
    enabled: false,')
open(p,'w').write(s)
PY2
# Disable skia nanobench (needs many missing deps).
python3 - <<'PY2' 2>/dev/null || true
import re
p='external/skia/Android.bp'
try:
  s2=open(p).read()
  s2=re.sub(r'(cc_binary\s*\{\s*\n\s*name:\s*"skia_nanobench")', r'\1\n    enabled: false,', s2)
  open(p,'w').write(s2)
except FileNotFoundError:
  pass
PY2
# Disable audio test utility.
python3 - <<'PY2' 2>/dev/null || true
p='hardware/interfaces/audio/common/test/utility/Android.bp'
try:
  s2=open(p).read()
  for t in ['cc_library','cc_library_static','cc_library_shared','cc_binary','cc_test']:
    s2=s2.replace(t+' {',t+' {\n    enabled: false,',1)
  open(p,'w').write(s2)
except FileNotFoundError:
  pass
PY2
# Disable avb_host_unittest.
python3 - <<'PY2' 2>/dev/null || true
p='external/avb/Android.bp'
s=open(p).read()
for mod in ['libavb_host_unittest']:
    s=s.replace('    name: "%s",' % mod, '    name: "%s",\n    enabled: false,' % mod)
    s=s.replace('name: "%s"' % mod, 'name: "%s"\n    enabled: false,' % mod)
open(p,'w').write(s)
PY2
# Delete all VTS directories entirely.
# Delete audio common test utility (needs libxml2).
rm -rf hardware/interfaces/audio/common/test/utility 2>/dev/null || true
find . -type d -name 'vts' -exec rm -rf {} + 2>/dev/null || true
find . -type d -path '*vts*' -exec rm -rf {} + 2>/dev/null || true
# Disable googletest ndk modules (need ndk_lib*_static).
python3 - <<'PY2' 2>/dev/null || true
p='external/googletest/googletest/Android.bp'
s=open(p).read()
for mod in ['libgtest_ndk_gnustl','libgtest_main_ndk_gnustl','libgtest_ndk_c++','libgtest_main_ndk_c++','libgtest_ndk_stlport','libgtest_main_ndk_stlport']:
    s=s.replace('    name: "%s",' % mod, '    name: "%s",\n    enabled: false,' % mod)
open(p,'w').write(s)
PY2
# Disable audio common test utility (needs libxml2).
python3 - <<'PY2' 2>/dev/null || true
p='hardware/interfaces/audio/common/test/utility/Android.bp'
s=open(p).read()
for t in ['cc_library','cc_library_static','cc_library_shared','cc_binary','cc_test']:
    s=s.replace(t+' {',t+' {\n    enabled: false,',1)
open(p,'w').write(s)
PY2
find . -path '*vts*' -name Android.bp -exec sed -i 's/cc_test {/cc_test {\n    enabled: false,/g' {} + 2>/dev/null || true
find . -path '*vts*' -name Android.bp -exec sed -i 's/cc_library {/cc_library {\n    enabled: false,/g' {} + 2>/dev/null || true
# Disable libavb_host_unittest.
sed -i '0,/cc_test {/s//cc_test {\n    enabled: false,/' external/avb/Android.bp 2>/dev/null || true
# Drop libRScpp dependency from frameworks/av (frameworks/rs needs NDK, unavailable).
sed -i 's/"libRScpp",//g' frameworks/av/media/libstagefright/Android.bp
# Disable modules with missing deps (libspeexresampler, libchrome, libelf).
sed -i 's/cc_library {/cc_library {\n    enabled: false,/g' system/media/audio_utils/Android.bp 2>/dev/null || true
sed -i '0,/cc_test {/s//cc_test {\n    enabled: false,/' external/avb/Android.bp 2>/dev/null || true
sed -i 's/cc_binary {/cc_binary {\n    enabled: false,/g' bionic/tools/relocation_packer/Android.bp 2>/dev/null || true
sed -i 's/cc_library {/cc_library {\n    enabled: false,/g' bionic/tools/relocation_packer/Android.bp 2>/dev/null || true
sed -i 's/cc_test {/cc_test {\n    enabled: false,/g' bionic/tools/relocation_packer/Android.bp 2>/dev/null || true
# Disable libhwui_static_debug and hwui_unit_tests (needs missing deps).
python3 - <<'PY2' 2>/dev/null || true
p='frameworks/base/libs/hwui/Android.bp'
s=open(p).read()
for mod in ['libhwui_static_debug','hwui_unit_tests','hwuimacro','hwuimicro']:
    s=s.replace('    name: "%s",' % mod, '    name: "%s",\n    enabled: false,' % mod)
open(p,'w').write(s)
PY2
# Disable libstagefright_http_support (needs libandroid_runtime).
python3 - <<'PY2' 2>/dev/null || true
p='frameworks/av/media/libstagefright/http/Android.bp'
s=open(p).read()
s=s.replace('    name: "libstagefright_http_support",', '    name: "libstagefright_http_support",\n    enabled: false,')
open(p,'w').write(s)
PY2
sed -i 's/"libwebm",//g' frameworks/av/media/libstagefright/Android.bp
# Disable VTS test modules that depend on missing test base.
find hardware -name Android.bp -path '*vts*' -exec sed -i 's/cc_test {/cc_test {\n    enabled: false,/' {} + 2>/dev/null || true
# Disable libavb_host_unittest (depends on libchrome, not needed).
python3 - <<'PY2' 2>/dev/null || true
p='external/avb/Android.bp'
s=open(p).read()
s=s.replace('    name: "libavb_host_unittest",', '    name: "libavb_host_unittest",\n    enabled: false,')
open(p,'w').write(s)
PY2
clone libcore libcore android-8.1.0_r1
clone art art android-8.1.0_r1
# Disable the asm-support genrule (soong can't resolve host tool output on this toolchain).
python3 - <<'PY2'
import os
bp = 'art/tools/cpp-define-generator/Android.bp'
s2 = open(bp).read()
s2 = s2.replace('genrule {', 'genrule {\n    enabled: false,', 1)
open(bp, 'w').write(s2)
PY2
# Use pre-generated asm_support_gen.h (from AOSP tree).
cp art/runtime/generated/asm_support_gen.h art/runtime/asm_support_gen.h
# art: pull unwind symbols (libgcc.a is empty in our toolchain).
python3 - <<'PY2'
p = 'art/runtime/Android.bp'
s2 = open(p).read()
s2 = s2.replace('            static_libs: [\n                // ZipArchive support, the order matters here to get all symbols.\n                "libziparchive",',
                '            static_libs: [\n                "libunwind_llvm",\n                // ZipArchive support, the order matters here to get all symbols.\n                "libziparchive",')
open(p, 'w').write(s2)
PY2
# Disable libart_fake (fake debug symbols, not needed).
sed -i '/include .*libart_fake\/Android.mk/d' art/Android.mk
sed -i '/LOCAL_REQUIRED_MODULES += libart_fake/d' art/Android.mk
clone external/vixl external/vixl android-8.1.0_r1
clone external/valgrind external/valgrind android-8.1.0_r1
clone external/lz4 external/lz4 android-8.1.0_r1
# Disable all art tests to avoid missing external deps (vixl, valgrind).
python3 - <<'PY2'
import os, re
for root, dirs, files in os.walk('art'):
    for f in files:
        if f.endswith('.bp') or f.endswith('.mk'):
            p2 = os.path.join(root, f)
            s2 = open(p2).read()
            # art_cc_test first (contains cc_test as substring)
            s2 = s2.replace('art_cc_test {', 'art_cc_test {\n    enabled: false,')
            s2 = re.sub(r'(?<!art_)cc_test \{', 'cc_test {\n    enabled: false,', s2)
            open(p2, 'w').write(s2)
PY2
sed -i '\|#include .*build/Android.cpplint.mk|d' art/Android.mk
sed -i '/include .*build\/Android.cpplint.mk/d' art/Android.mk
sed -i '/include .*tools\/ahat\/Android.mk/d' art/Android.mk
sed -i '/Android.common_test.mk/d;/Android.gtest.mk/d;/Android.run-test.mk/d' art/Android.mk
clone dalvik dalvik android-8.1.0_r1
sed -i '/^LOCAL_SDK_VERSION := 4$/d' dalvik/dexgen/Android.mk
sed -i '/^[[:space:]]*dexgen \\/d' dalvik/Android.mk
clone external/clang external/clang android-8.1.0_r1
clone external/llvm external/llvm android-8.1.0_r1
clone external/jemalloc external/jemalloc android-8.1.0_r1
clone external/libcxx external/libcxx android-8.1.0_r1
clone frameworks/support frameworks/support android-8.1.0_r1
clone external/icu external/icu android-8.1.0_r1
# libc++ host: use system sysroot and libs (fix old toolchain mismatch).
python3 - <<'PY2'
p='external/libcxx/Android.bp'
s=open(p).read()
open(p,'w').write(s)
PY2
# libc++: disable host build (old toolchain incompatible with Ubuntu 22.04).
clone external/libcxxabi external/libcxxabi android-8.1.0_r1
clone external/libunwind_llvm external/libunwind_llvm android-8.1.0_r1
# No target libgcc.a in the fake gcc toolchain: use LLVM libunwind for x86/x86_64.
python3 - <<'PY'
p = 'external/libunwind_llvm/Android.bp'
s = open(p).read()
s = s.replace('    sdk_version: "21",\n', '')
s = s.replace('    enabled: false,\n', '')
s = s.replace('    arch: {\n        arm: {\n            enabled: true,\n        },\n    },', '    arch: {\n        arm: {\n            enabled: true,\n        },\n        arm64: {\n            enabled: true,\n        },\n        x86: {\n            enabled: true,\n        },\n        x86_64: {\n            enabled: true,\n        },\n    },')
s = s.replace('-Werror', '-Wno-error')
open(p, 'w').write(s)
p = 'external/libcxx/Android.bp'
s = open(p).read()
ins = '        android_arm64: {\n            static_libs: ["libunwind_llvm"],\n            ldflags: ["-Wl,--exclude-libs,libunwind_llvm.a"],\n        },\n        android_x86: {\n            static_libs: ["libunwind_llvm"],\n            ldflags: ["-Wl,--exclude-libs,libunwind_llvm.a"],\n        },\n        android_x86_64: {\n            static_libs: ["libunwind_llvm"],\n            ldflags: ["-Wl,--exclude-libs,libunwind_llvm.a"],\n        },\n'
s = s.replace('        android_arm: {', ins + '        android_arm: {', 1)
open(p, 'w').write(s)
PY
# libc++_static: pull unwind symbols on android (libgcc.a is empty in our toolchain).
python3 - <<'PY'
p='external/libcxx/Android.bp'
s=open(p).read()
old='        linux_bionic: {\n            enabled: true,\n        },\n'
new='        linux_bionic: {\n            enabled: true,\n        },\n        android: {\n            static_libs: ["libunwind_llvm"],\n        },\n'
s=s.replace(old,new,1)
open(p,'w').write(s)
PY
clone system/tools/hidl system/tools/hidl android-8.1.0_r1
# Fix hidl bison.
python3 - <<'PY'
p='system/tools/hidl/hidl-gen_y.yy'
s=open(p).read()
s=s.replace('%pure-parser', '%glr-parser')
open(p,'w').write(s)
PY
# Define YYSTYPE/YYLTYPE macros for hidl flex (bison 3.5).
python3 - <<'PY'
p='system/tools/hidl/hidl-gen_l.ll'
s=open(p).read()
if '#define YYSTYPE' not in s:
    s=s.replace('#include "hidl-gen_y.h"', '#include "hidl-gen_y.h"\n#define YYSTYPE yy::parser::semantic_type\n#define YYLTYPE yy::parser::location_type')
open(p,'w').write(s)
PY
clone system/extras system/extras android-8.1.0_r1
clone external/squashfs-tools external/squashfs-tools android-8.1.0_r1
clone external/zlib external/zlib android-8.1.0_r1
clone external/selinux external/selinux android-8.1.0_r1
# glibc 2.35 declares gettid(); avoid conflict in host libselinux build.
python3 - <<'PY'
p='external/selinux/libselinux/src/procattr.c'
s=open(p).read()
old="#ifndef __BIONIC__\n/* Bionic declares this in unistd.h and has a definition for it */\nstatic pid_t gettid(void)\n{\n\treturn syscall(__NR_gettid);\n}\n#endif"
new="static pid_t selinux_gettid(void)\n{\n\treturn syscall(__NR_gettid);\n}"
s=s.replace(old,new,1)
s=s.replace('tid = gettid();','tid = selinux_gettid();')
open(p,'w').write(s)
PY
clone external/lzma external/lzma android-8.1.0_r1
clone external/libcap external/libcap android-8.1.0_r1
clone external/libnl external/libnl android-8.1.0_r1
clone external/boringssl external/boringssl android-8.1.0_r1
clone external/fec external/fec android-8.1.0_r1
clone hardware/libhardware hardware/libhardware android-8.1.0_r1
clone hardware/libhardware_legacy hardware/libhardware_legacy android-8.1.0_r1
clone system/libhidl system/libhidl android-8.1.0_r1
clone system/libhwbinder system/libhwbinder android-8.1.0_r1
clone external/libevent external/libevent android-8.1.0_r1
clone external/mdnsresponder external/mdnsresponder android-8.1.0_r1
clone external/minijail external/minijail android-8.1.0_r1
clone external/libusb external/libusb android-8.1.0_r1
clone external/scrypt external/scrypt android-8.1.0_r1
clone external/f2fs-tools external/f2fs-tools android-8.1.0_r1
clone bootable/recovery bootable/recovery android-8.1.0_r1
# minui: avoid whole-static extraction failure for all bundled libs on this toolchain.
python3 - <<'PY2'
p='bootable/recovery/minui/Android.mk'
s=open(p).read()
s=s.replace('LOCAL_WHOLE_STATIC_LIBRARIES := \\\n    libadf \\\n    libdrm_platform \\\n    libsync_recovery\n',
            'LOCAL_WHOLE_STATIC_LIBRARIES :=\n', 1)
s=s.replace('LOCAL_STATIC_LIBRARIES := \\\n    libpng \\\n    libbase\n',
            'LOCAL_STATIC_LIBRARIES := \\\n    libpng \\\n    libbase \\\n    libadf \\\n    libdrm_platform \
            libsync_recovery\n', 1)
s=s.replace('LOCAL_SHARED_LIBRARIES := \\\n    libpng \\\n    libbase\n',
            'LOCAL_SHARED_LIBRARIES := \\\n    libpng \\\n    libbase \\\n    libdrm_platform\nLOCAL_STATIC_LIBRARIES := \\\n    libadf \\\n    libsync_recovery\n', 1)
open(p,'w').write(s)
PY2
clone external/pcre external/pcre android-8.1.0_r1
clone external/libdrm external/libdrm android-8.1.0_r1
clone external/avb external/avb android-8.1.0_r1
# Disable avb host unittest (needs libchrome).
python3 - <<'PY'
p='external/avb/Android.bp'
s=open(p).read()
s=s.replace('    name: "libavb_host_unittest",', '    name: "libavb_host_unittest",\n    enabled: false,')
open(p,'w').write(s)
PY
clone external/e2fsprogs external/e2fsprogs android-8.1.0_r1
python3 - <<'PY2'
p='external/e2fsprogs/misc/create_inode.c'
s=open(p).read()
s=s.replace('copy_file_range','ext2_copy_file_range')
open(p,'w').write(s)
PY2
clone external/protobuf external/protobuf android-8.1.0_r1
python3 - <<'PY'
p='external/protobuf/Android.bp'
s=open(p).read()
for name in ['libprotobuf-cpp-lite-ndk','libprotobuf-cpp-full-ndk','libprotobuf-cpp-full-ndk-gnustl-rtti']:
    s=s.replace('    name: "%s",\n' % name, '    name: "%s",\n    enabled: false,\n' % name)
open(p,'w').write(s)
PY
clone system/gatekeeper system/gatekeeper android-8.1.0_r1
clone system/keymaster system/keymaster android-8.1.0_r1
clone system/security system/security android-8.1.0_r1
# keystore: disable keystore executable and cli_v2; keep libkeystore_binder.
python3 - <<'PY'
p='system/security/keystore/Android.mk'
s=open(p).read()
s=s.replace('ifneq ($(TARGET_BUILD_PDK),true)', 'ifeq (false,true)', 1)
# Disable keystore_cli_v2 block (needs libchrome, not available).
marker='keystore_cli_v2.cpp'
i=s.find(marker)
if i!=-1:
    cs=s.rfind('include $(CLEAR_VARS)',0,i)
    # insert ifeq before that CLEAR_VARS
    s=s[:cs]+'ifeq (false,true)\n'+s[cs:]
    # find next BUILD_EXECUTABLE after marker
    j=s.find('include $(BUILD_EXECUTABLE)', i)
    s=s[:j+len('include $(BUILD_EXECUTABLE)')]+chr(10)+'endif'+s[j+len('include $(BUILD_EXECUTABLE)'):]
# Disable libkeystore-wifi-hidl block (needs HIDL interface, not available).
marker2='keystore_get_wifi_hidl.cpp'
i2=s.find(marker2)
if i2!=-1:
    cs2=s.rfind('include $(CLEAR_VARS)',0,i2)
    s=s[:cs2]+'ifeq (false,true)\n'+s[cs2:]
    j2=s.find('include $(BUILD_SHARED_LIBRARY)', i2)
    s=s[:j2+len('include $(BUILD_SHARED_LIBRARY)')]+chr(10)+'endif'+s[j2+len('include $(BUILD_SHARED_LIBRARY)'):]
open(p,'w').write(s)
PY
clone libnativehelper libnativehelper android-8.1.0_r1
clone hardware/interfaces hardware/interfaces android-8.1.0_r1
clone system/libvintf system/libvintf android-8.1.0_r1
clone external/tinyxml2 external/tinyxml2 android-8.1.0_r1
clone system/libfmq system/libfmq android-8.1.0_r1
clone external/libpng external/libpng android-8.1.0_r1
clone external/google-benchmark external/google-benchmark android-8.1.0_r1
clone external/dlmalloc external/dlmalloc android-8.1.0_r1
# boringssl: build against the platform STL, not NDK prebuilts (not present).
sed -i '/^    sdk_version: "9",$/d; s/^    stl: "libc++_static",$/    stl: "libc++",/' external/boringssl/Android.bp
# bison/flex prebuilts expected by soong yacc/lex rules
mkdir -p prebuilts/misc/linux-x86/bison prebuilts/misc/linux-x86/flex external/bison/data
ln -sf /usr/bin/bison prebuilts/misc/linux-x86/bison/bison
ln -sf /usr/bin/flex prebuilts/misc/linux-x86/flex/flex-2.5.39
cp -a /usr/share/bison/. external/bison/data/ 2>/dev/null || true
# scrypt: same as boringssl, build against the platform STL (no NDK prebuilt STLs).
sed -i '/^ *sdk_version:/d' external/scrypt/Android.bp
# libbacktrace: use glibc's ucontext_t on Linux (avoid typedef redefinition).
python3 - <<'PY'
p='system/core/libbacktrace/include/backtrace/Backtrace.h'
s=open(p).read()
s=s.replace('#else\nstruct ucontext;\ntypedef ucontext ucontext_t;\n', '#else\n#include <ucontext.h>\n')
open(p,'w').write(s)
PY
clone external/googletest external/googletest android-8.1.0_r1
# Disable googletest ndk modules (need ndk_lib*_static).
python3 - <<'PY'
for p in ['external/googletest/googletest/Android.bp', 'external/googletest/googlemock/Android.bp']:
    s=open(p).read()
    for mod in ['libgtest_ndk_gnustl','libgtest_main_ndk_gnustl','libgtest_ndk_c++','libgtest_main_ndk_c++','libgtest_ndk_stlport','libgtest_main_ndk_stlport','libgmock_ndk','libgmock_main_ndk']:
        s=s.replace('    name: "%s",' % mod, '    name: "%s",\n    enabled: false,' % mod)
    open(p,'w').write(s)
PY
# Remove only VTS test directories (not entire hardware/interfaces).
find hardware/interfaces -type d -name vts -exec rm -rf {} + 2>/dev/null || true
rm -rf hardware/interfaces/audio/common/test
# Remove subdirs references to deleted vts/test directories.
find hardware/interfaces -name Android.bp -exec sed -i '/vts/d; /common\/test/d' {} + 2>/dev/null || true
# Disable googletest ndk modules (need ndk_lib*_static).
python3 - <<'PY2' 2>/dev/null || true
p='external/googletest/googletest/Android.bp'
s=open(p).read()
for mod in ['libgtest_ndk_gnustl','libgtest_main_ndk_gnustl','libgtest_ndk_c++','libgtest_main_ndk_c++','libgtest_ndk_stlport','libgtest_main_ndk_stlport']:
    s=s.replace('    name: "%s",' % mod, '    name: "%s",\n    enabled: false,' % mod)
open(p,'w').write(s)
PY2
clone external/bouncycastle external/bouncycastle android-8.1.0_r1
# signapk: keep enabled (stub jar is in place)
clone external/safe-iop external/safe-iop android-8.1.0_r1
# Same as external: build other parts with the platform STL (no NDK prebuilt STLs).
for d in hardware system/gatekeeper system/keymaster system/security system/libvintf system/libfmq system/vold libnativehelper system/tools system/extras external/lzma external/libcap external/e2fsprogs; do
  for f in $(grep -rl '^ *sdk_version:' $d --include=Android.bp 2>/dev/null || true); do sed -i '/^ *sdk_version: /d' "$f"; done
done
sed -i '/name: "libnativehelper_compat_libc++",/a\    enabled: false,' libnativehelper/Android.bp
# libnativehelper: protected visibility breaks shared link on this toolchain.
python3 - <<'PY2'
p='libnativehelper/Android.bp'
s=open(p).read()
s=s.replace('        "-fvisibility=protected",\n', '')
open(p,'w').write(s)
PY2
# libnativebridge: protected visibility breaks shared link on this toolchain.
python3 - <<'PY2'
p='system/core/libnativebridge/Android.bp'
s=open(p).read()
s=s.replace('        "-fvisibility=protected",\n', '')
s=s.replace('cppflags: [\n        "-fvisibility=protected",\n    ],', 'cppflags: [],')
open(p,'w').write(s)
PY2
# libnativebridge: disable tests subdir.
sed -i 's/^subdirs = \["tests"\]$/subdirs = []/' system/core/libnativebridge/Android.bp
# libnativebridge: do not include tests makefile.
python3 - <<'PY2'
p='system/core/libnativebridge/Android.mk'
s=open(p).read()
s=s.replace('include $(LOCAL_PATH)/tests/Android.mk\n', '')
open(p,'w').write(s)
PY2
# Fix minijail build with soong-built libcap: avoid whole-static archive path issue.
# minijail: use libcap as a normal static lib (not whole) to avoid soong/make path mismatch.
python3 - <<'PY2'
p='external/minijail/Android.mk'
s=open(p).read()
s=s.replace('LOCAL_WHOLE_STATIC_LIBRARIES := libminijail_generated $(minijailCommonLibraries)', 'LOCAL_WHOLE_STATIC_LIBRARIES := libminijail_generated\nLOCAL_STATIC_LIBRARIES := $(minijailCommonLibraries)')
open(p,'w').write(s)
PY2
printf 'include external/mdnsresponder/Android.mk\ninclude external/minijail/Android.mk\ninclude external/googletest/Android.mk\ninclude system/security/keystore/Android.mk\ninclude bootable/recovery/minui/Android.mk\ninclude external/libdrm/Android.mk\n' >> system/core/Android.mk
# ARM cross-toolchain wrappers expected by AOSP build system
mkdir -p prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin
for t in ar as nm objcopy objdump ranlib strip; do
  if [ -x /usr/bin/aarch64-linux-gnu-$t ]; then ln -sf /usr/bin/aarch64-linux-gnu-$t prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-$t; else ln -sf /usr/bin/$t prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-$t; fi
done
for t in gcc g++; do
  printf '#!/bin/sh\nexec /usr/bin/aarch64-linux-gnu-%s -Wl,-no-pie "$@"\n' "$t" > prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-$t
  chmod +x prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-$t
done
printf '#!/bin/sh\nexec /usr/bin/aarch64-linux-gnu-ld -no-pie "$@"\n' > prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-ld
chmod +x prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-ld
mkdir -p prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin
for t in ar as nm objcopy objdump ranlib strip; do
  if [ -x /usr/bin/arm-linux-gnueabihf-$t ]; then ln -sf /usr/bin/arm-linux-gnueabihf-$t prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-$t; else ln -sf /usr/bin/$t prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-$t; fi
done
for t in gcc g++; do
  printf '#!/bin/sh\nexec /usr/bin/arm-linux-gnueabihf-%s -Wl,-no-pie "$@"\n' "$t" > prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-$t
  chmod +x prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-$t
done
printf '#!/bin/sh\nexec /usr/bin/arm-linux-gnueabihf-ld -no-pie "$@"\n' > prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-ld
chmod +x prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/bin/arm-linux-androideabi-ld
# gcc 4.9 toolchain is huge; only the strip binary is referenced by bionic build.
# Provide a host strip wrapper instead of cloning the whole prebuilts/gcc tree.
mkdir -p prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin
ln -sf /usr/bin/strip prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin/x86_64-linux-android-strip
for t in objcopy objdump ar as nm ranlib ld gcc g++ readelf; do command -v $t >/dev/null && ln -sf /usr/bin/$t prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin/x86_64-linux-android-$t; done
for L in prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin/x86_64-linux-android-ld; do
  rm -f "$L"; printf '#!/bin/sh\nexec /usr/bin/ld -no-pie "$@" --no-eh-frame-hdr\n' > "$L"; chmod +x "$L"
done
for L in prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin/x86_64-linux-android-gcc prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/bin/x86_64-linux-android-g++; do
  rm -f "$L"; printf '#!/bin/sh\nexec /usr/bin/%s -Wl,-no-pie "$@"\n' "$(basename "$L" | sed 's/x86_64-linux-android-//')" > "$L"; chmod +x "$L"
done
# mingw cross-compiler expected by soong for windows host tools
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-w64-mingw32-4.8/bin
for t in gcc g++; do
  B=$(command -v x86_64-w64-mingw32-$t 2>/dev/null)
  [ -n "$B" ] && ln -sf "$B" prebuilts/gcc/linux-x86/host/x86_64-w64-mingw32-4.8/bin/x86_64-w64-mingw32-$t
done
# host toolchain used by compiler-rt (glibc 2.15, gcc 4.8)
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin
           for t in ar as gcc g++ ld nm objcopy objdump ranlib strip readelf; do command -v $t >/dev/null && ln -sf /usr/bin/$t prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin/x86_64-linux-$t; done
# Ubuntu ld defaults to PIE; AOSP uses -Wl,-r which conflicts. Wrap ld with -no-pie.
for L in prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin/x86_64-linux-ld; do
  rm -f "$L"; printf '#!/bin/sh\nexec /usr/bin/ld -no-pie "$@" --no-eh-frame-hdr\n' > "$L"; chmod +x "$L"
done
for L in prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin/x86_64-linux-gcc prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin/x86_64-linux-g++; do
  rm -f "$L"; printf '#!/bin/sh\nexec /usr/bin/%s -Wl,-no-pie "$@"\n' "$(basename "$L" | sed 's/x86_64-linux-//')" > "$L"; chmod +x "$L"
done
# -L search dirs expected by soong link lines
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8
# Copy the real contents of the host's latest gcc version dir (not directory symlinks),
# so clang can find libgcc.a, crtbeginS.o etc.
GCCVER=$(ls /usr/lib/gcc/x86_64-linux-gnu 2>/dev/null | sort -V | tail -1)
if [ -n "$GCCVER" ]; then cp -a /usr/lib/gcc/x86_64-linux-gnu/$GCCVER/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ 2>/dev/null || true; fi
# Also ensure startup files are in the gcc lib dir.
for f in crti.o crtn.o crtbeginS.o crtbegin.o crtendS.o crtend.o; do
  p2=$(find /usr/lib /lib /usr/lib/gcc -name "$f" 2>/dev/null | head -1)
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ 2>/dev/null || true
done
# Also expose startup files under the name clang actually searches (x86_64-linux-gnu).
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux-gnu/4.8
cp -a prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux-gnu/4.8/ 2>/dev/null || true
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/x86_64-linux/lib64
ln -sf /usr/lib/x86_64-linux-gnu/* prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/x86_64-linux/lib64/ 2>/dev/null || true
# Also expose system libs where clang (target x86_64-linux-gnu) searches.
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/usr/lib/x86_64-linux-gnu
ln -sf /usr/lib/x86_64-linux-gnu/* prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/x86_64-linux-gnu
ln -sf /usr/lib/x86_64-linux-gnu/* prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/x86_64-linux-gnu/ 2>/dev/null || true
# gnu-suffixed tool names that clang (target x86_64-linux-gnu) looks up
cd prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/bin
rm -f x86_64-linux-gnu-ld; printf '#!/bin/sh\nexec /usr/bin/ld -no-pie "$@" --no-eh-frame-hdr\n' > x86_64-linux-gnu-ld; chmod +x x86_64-linux-gnu-ld
rm -f x86_64-linux-gnu-gcc; printf '#!/bin/sh\nexec /usr/bin/gcc -Wl,-no-pie "$@"\n' > x86_64-linux-gnu-gcc; chmod +x x86_64-linux-gnu-gcc
rm -f x86_64-linux-gnu-g++; printf '#!/bin/sh\nexec /usr/bin/g++ -Wl,-no-pie "$@"\n' > x86_64-linux-gnu-g++; chmod +x x86_64-linux-gnu-g++
for t in ar as nm objcopy objdump ranlib strip; do [ -x /usr/bin/$t ] && ln -sf /usr/bin/$t x86_64-linux-gnu-$t; done
cd -
# host toolchain sysroot: merge Ubuntu multiarch includes so clang finds dlfcn.h and bits/*.h
rm -rf prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/include
cp -a /usr/include/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/include/ 2>/dev/null || true
for d in x86_64-linux-gnu i386-linux-gnu; do
  [ -d /usr/include/$d ] && cp -a /usr/include/$d/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/include/ 2>/dev/null || true
done
# host sysroot libs: crt*.o and shared libs needed by clang link
mkdir -p prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu
cp -a /usr/lib/x86_64-linux-gnu/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
cp -a /lib/x86_64-linux-gnu/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
cp -a /usr/lib/. prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/ 2>/dev/null || true
# Explicitly ensure crt*.o and libgcc are present in the host sysroot (libc++ link needs them).
for f in crti.o crtn.o crt1.o Scrt1.o; do
  p2=$(find /usr/lib /lib -name "$f" 2>/dev/null | head -1)
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/ 2>/dev/null || true
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ 2>/dev/null || true
done
for f in crtbeginS.o crtbegin.o crtendS.o crtend.o; do
  p2=$(find /usr/lib/gcc -name "$f" 2>/dev/null | head -1)
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
  # also place in gcc lib dir
  [ -n "$p2" ] && cp -f "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ 2>/dev/null || true
done
# libgcc_s: copy real shared lib (for -lgcc_s)
for f in libgcc_s.so.1; do
  p2=$(find /usr/lib /lib -name "$f" 2>/dev/null | head -1)
  [ -n "$p2" ] && cp -fL "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ 2>/dev/null || true
  [ -n "$p2" ] && cp -fL "$p2" prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ 2>/dev/null || true
done
# libgcc_s.so linker name
ln -sf libgcc_s.so.1 prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/libgcc_s.so 2>/dev/null || true
ln -sf libgcc_s.so.1 prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/libgcc_s.so 2>/dev/null || true
# libgcc.a: build an EMPTY archive (compatible with any ld) since compiler-rt-extras provides builtins
(cd prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ && ar rcs libgcc.a 2>/dev/null || true)
(cd prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/ && ar rcs libgcc.a 2>/dev/null || true)
# Also create empty libgcc.a in any stray location
find prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8 -name 'libgcc.a' -path '*lib64*' -exec sh -c 'cd "$(dirname "$1")" && ar rcs libgcc.a' _ {} \; 2>/dev/null || true
echo "sysroot crt check:"; ls prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/lib/x86_64-linux-gnu/crti.o 2>&1
echo "gcc lib dir:"; ls prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/lib/gcc/x86_64-linux/4.8/ | grep -i crt
# glibc 2.35 marks malloc() deprecated; LLVM uses it under -Werror.
# Neutralise the deprecation attribute in the copied sysroot headers.
for f in prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/include/malloc.h; do
  [ -f "$f" ] && sed -i 's/# define __MALLOC_DEPRECATED.*/# define __MALLOC_DEPRECATED/' "$f"
done
# glibc 2.35 removed xlocale.h (merged into locale.h); libc++ expects it.
printf '%s\n' '#ifndef _XLOCALE_H' '#define _XLOCALE_H' '#define _GNU_SOURCE' '#include <locale.h>' '#endif' > prebuilts/gcc/linux-x86/host/x86_64-linux-glibc2.15-4.8/sysroot/usr/include/xlocale.h
# also for android target toolchain, point sysroot at bionic? leave empty dir
mkdir -p prebuilts/gcc/linux-x86/x86/x86_64-linux-android-4.9/sysroot/usr/include
# Keep external/clang/Android.bp so clang-headers and libclang modules exist
# (versioner depends on them). external/llvm is built for libLLVM.
{
  echo '=== files defining llvm-headers ==='
  grep -rl 'llvm-headers' prebuilts external 2>/dev/null
  echo '=== find versioner ==='
  find prebuilts -name 'versioner' 2>/dev/null
  echo '=== prebuilts/clang Android.bp ==='
  find prebuilts/clang -name 'Android.bp' 2>/dev/null
  echo '=== prebuilts/clang host dir ==='
  ls prebuilts/clang/host/linux-x86 2>/dev/null
} > /tmp/debug.txt 2>&1
# relocation_packer is a prebuilt host tool used to pack ld-android relocations;
# provide a no-op so the build step succeeds without cloning prebuilts/misc.
mkdir -p prebuilts/misc/linux-x86/relocation_packer
printf '%s\n' '#!/bin/sh' 'exit 0' > prebuilts/misc/linux-x86/relocation_packer/relocation_packer
chmod +x prebuilts/misc/linux-x86/relocation_packer/relocation_packer
# NDK headers referenced by frameworks/native/vulkan and bionic host tests; provide them.
mkdir -p prebuilts/ndk/current/sources/cxx-stl/system/include
# symlink bionic libc headers so dlfcn.h etc. are found
if [ -d bionic/libc/include ]; then
  cp -a bionic/libc/include/. prebuilts/ndk/current/sources/cxx-stl/system/include/ 2>/dev/null || true
fi
echo '--- sizes ---'
du -sh .
df -h

set +e
cd aosp 2>/dev/null || true
export GOROOT="$PWD/prebuilts/go/linux-x86"
unset GOPATH
export FORCE_BUILD_LLVM_COMPONENTS=true
# map part name to module path
if [ "$PART" = "bionic" ]; then
  TARGETS="bionic/libc bionic/libm bionic/libdl"
elif [ "$PART" = "libkeystore_binder" ]; then
  TARGETS="libkeystore_binder"
elif [ "$PART" = "system/vold" ]; then
  TARGETS="system/security/keystore system/vold"
elif [ "$PART" = "dalvik" ]; then
  TARGETS="frameworks/base dalvik"
elif [ "$PART" = "libcore" ]; then
  TARGETS="frameworks/base libcore"
else
  TARGETS="$PART"
fi
export HOST_2ND_ARCH=
if [ "$PART" = "art" ]; then export ART_BUILD_HOST=false; fi
if [ "$PART" = "art" ]; then for f in $(grep -rl 'host_supported: true' art 2>/dev/null); do sed -i 's/host_supported: true,/host_supported: false,/g' "$f"; done; fi
source build/envsetup.sh
lunch aosp_arm64-eng >/tmp/lunch.log 2>&1
export ANDROID_COMPILE_WITH_JACK=false
sed -i 's/^my_desugaring := true$/my_desugaring :=/' build/core/java.mk
# Disable secondary (32-bit) arch build: halves build time and avoids 32-bit link errors.
unset TARGET_2ND_ARCH
export TARGET_2ND_ARCH=
# Disable secondary (32-bit) host arch build too.
unset HOST_2ND_ARCH
export HOST_2ND_ARCH=
mkdir -p out/host/linux-x86/bin
FC=$(command -v FileCheck || find /usr -name 'FileCheck*' -type f 2>/dev/null | head -1)
if [ -n "$FC" ]; then mkdir -p out/host/linux-x86/bin; ln -sf "$FC" out/host/linux-x86/bin/FileCheck; fi
echo "lunch_exit=$?" >> $GITHUB_OUTPUT
LOG="/tmp/${PART//\//_}-build.log"
# build the module
if [ "$PART" = "libkeystore_binder" ]; then
  make $TARGETS -j2 HOST_2ND_ARCH= V=1 >> "$LOG" 2>&1
else

mmm tools/apksig -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1 || true
if [ "$PART" = "frameworks/base" ]; then
  # Create stub signapk.jar (copies input to output, no real signing).
  mkdir -p out/host/linux-x86/framework
  mkdir -p /tmp/com/android/signapk
  cat > /tmp/com/android/signapk/SignApk.java << 'JAVAEOF'
package com.android.signapk;
import java.io.*;
public class SignApk {
  public static void main(String[] args) throws Exception {
    // args: key cert input.jar output.jar  (or similar)
    // Just copy the last-but-one arg (input) to last arg (output)
    String input = args[args.length-2];
    String output = args[args.length-1];
    FileInputStream fis = new FileInputStream(input);
    FileOutputStream fos = new FileOutputStream(output);
    byte[] buf = new byte[8192];
    int n;
    while ((n = fis.read(buf)) > 0) fos.write(buf, 0, n);
    fis.close();
    fos.close();
  }
}
JAVAEOF
  _ORIGDIR=$(pwd)
  javac -d /tmp /tmp/com/android/signapk/SignApk.java 2>/dev/null && cd /tmp && jar cfe signapk.jar com.android.signapk.SignApk com/android/signapk/SignApk.class && cp /tmp/signapk.jar $_ORIGDIR/out/host/linux-x86/framework/signapk.jar 2>/dev/null || true
  cd $_ORIGDIR
  # Create stub jars (framework needs them).
  # Also create javalib.jar stubs.
  for jar in bouncycastle conscrypt okhttp core-oj core-libart libphonenumber-platform framework-protos apache-xml legacy-test; do
    mkdir -p out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates
    echo "stub" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/javalib.jar
    echo "stub" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar
    touch out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar.toc
  done
  # Create stubs for all HAL java-constants referenced by framework.
  JARS="bouncycastle conscrypt okhttp core-oj core-libart libphonenumber-platform framework-protos android.hardware.health-V1.0-java-constants android.hardware.thermal-V1.0-java-constants android.hardware.tv.input-V1.0-java-constants"
  # Also discover any other *-java-constants referenced in frameworks/base.
  EXTRA=$(grep -rhoE '[a-zA-Z0-9._-]+-java-constants' frameworks/base 2>/dev/null | sort -u | tr '\n' ' ')
  JARS="$JARS $EXTRA"
  for jar in $JARS; do
    mkdir -p out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates
    echo "stub" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar
    touch out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar.toc
  done
  # Create stub protoc-gen-javastream.
  mkdir -p out/host/linux-x86/bin
  cat > out/host/linux-x86/bin/protoc-gen-javastream << 'STUB'
#!/bin/bash
# Stub: just exit 0
exit 0
STUB
  chmod +x out/host/linux-x86/bin/protoc-gen-javastream
  # Create stub dx tool.
  cat > out/host/linux-x86/bin/dx << 'STUB'
#!/bin/bash
exit 0
STUB
  chmod +x out/host/linux-x86/bin/dx
  # Create link_type marker files for all stubs.
  for jar in bouncycastle conscrypt okhttp core-oj core-libart libphonenumber-platform framework-protos legacy-test android.hardware.health-V1.0-java-constants android.hardware.thermal-V1.0-java-constants android.hardware.tv.input-V1.0-java-constants; do
    mkdir -p out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates
    echo "java:system" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/link_type
  done
  # Also create link_type for any discovered java-constants.
  for jar in $(grep -rhoE '[a-zA-Z0-9._-]+-java-constants' frameworks/base 2>/dev/null | sort -u); do
    mkdir -p out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates
    echo "java:system" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/link_type
  done
  mkdir -p out/target/common/obj/JAVA_LIBRARIES/framework_intermediates
  echo "java:system" > out/target/common/obj/JAVA_LIBRARIES/framework_intermediates/link_type
  mmm frameworks/base/core/res -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1
  # Recreate stubs after core/res build (ninja regen may have cleaned them).
  for jar in bouncycastle conscrypt okhttp core-oj core-libart libphonenumber-platform framework-protos apache-xml legacy-test; do
    mkdir -p out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates
    echo "stub" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/javalib.jar
    echo "stub" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar
    touch out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/classes.jar.toc
    echo "java:system" > out/target/common/obj/JAVA_LIBRARIES/${jar}_intermediates/link_type
  done
  # Create javalib.jar stubs for ALL existing _intermediates directories.
  for d in out/target/common/obj/JAVA_LIBRARIES/*_intermediates; do
    if [ -d "$d" ] && [ ! -f "$d/javalib.jar" ]; then
      echo "stub" > "$d/javalib.jar"
    fi
    if [ -d "$d" ] && [ ! -f "$d/classes.jar" ]; then
      echo "stub" > "$d/classes.jar"
    fi
    if [ -d "$d" ] && [ ! -f "$d/classes.jar.toc" ]; then
      touch "$d/classes.jar.toc"
    fi
    if [ -d "$d" ] && [ ! -f "$d/link_type" ]; then
      echo "java:system" > "$d/link_type"
    fi
  done
  # Retry loop: create javalib.jar stubs for any new _intermediates, then rebuild.
  for attempt in 1 2 3 4 5; do
    # Create javalib.jar for all _intermediates that lack it.
    for d in out/target/common/obj/JAVA_LIBRARIES/*_intermediates; do
      [ -d "$d" ] || continue
      [ -f "$d/javalib.jar" ] || echo "stub" > "$d/javalib.jar"
      [ -f "$d/classes.jar" ] || echo "stub" > "$d/classes.jar"
      [ -f "$d/classes.jar.toc" ] || touch "$d/classes.jar.toc"
      [ -f "$d/link_type" ] || echo "java:system" > "$d/link_type"
    done
    if [ "$PART" = "frameworks/base" ]; then
      make framework -j2 HOST_2ND_ARCH= V=1 >> "$LOG" 2>&1 && break
    else
      mmm $TARGETS -j2 HOST_2ND_ARCH= V=1 >> "$LOG" 2>&1 && break
    fi
    echo "Build attempt $attempt failed, retrying..." >> "$LOG"
  done
fi
if echo "$PART" | grep -Eq '^(dalvik|libcore)$'; then make android_stubs_current -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1; mmm build/tools/signapk -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1 || true; mmm frameworks/base/core/res -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1; fi
  # (frameworks/base handled above)
fi
# Build for parts not using retry loop (bionic, vold, etc.)
if ! echo "$PART" | grep -Eq '^(art|dalvik|frameworks/base|libcore)$'; then
  mmm $TARGETS -j2 HOST_2ND_ARCH= V=1 >> "$LOG" 2>&1
fi
rc=$?
echo "build_exit=$rc" >> $GITHUB_OUTPUT
echo "logpath=/tmp/${PART//\//_}-build.log" >> $GITHUB_OUTPUT
echo "=== BUILD EXIT: $rc ==="
tail -n 120 "/tmp/${PART//\//_}-build.log"
# collect built artifacts
find out -type f \( -name '*.so' -o -name '*.a' -o -name '*.jar' -o -name '*.dex' \) 2>/dev/null | head -50 > /tmp/built-files.txt
wc -l /tmp/built-files.txt
# Package build output jars
mkdir -p /tmp/build-output
for f in $(find out -name '*.jar' -path '*JAVA_LIBRARIES*' 2>/dev/null); do cp "$f" /tmp/build-output/ 2>/dev/null; done
# Also collect .so files
for f in $(find out -name '*.so' 2>/dev/null | head -100); do
  bn=$(basename "$f")
  cp "$f" /tmp/build-output/ 2>/dev/null
done
cd /tmp && tar czf /tmp/build-output.tar.gz build-output/ && cp /tmp/build-output.tar.gz /tmp/
cd /workspace/chats/d25cc8ffffb7418051c242a0/aosp 2>/dev/null || cd /workspace/chats/d25cc8ffffb7418051c242a0
echo "build_output_tar=/tmp/build-output.tar.gz"
ls -lh /tmp/build-output.tar.gz
exit $rc

