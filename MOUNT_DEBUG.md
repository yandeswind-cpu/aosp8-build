# Mount visibility debug log

## Problem
First stage init mounts /system (mount returns 0), but second stage stat() returns ENOENT for /system/bin/*.

## What was tried

1. **Direct mount in second stage** (empty fstab): mount ext4 /dev/block/vda /system rw returns 0, but wait /system/bin/logd 5 times out. stat() fails.

2. **Bind mount**: mount /mnt/system then bind to /system. Bind mount command doesn't execute (init skips it).

3. **Shared mount propagation**: `mount rootfs rootfs / shared rec` before mounting /system. Mount succeeds, stat() still fails.

4. **Skip re-exec** (same process): removed execv so first-stage mount persists in same process. Mount succeeds, stat() still fails. "Skipping re-exec" logged but files still invisible.

5. **Skip DoFirstStageMount entirely**: property_init fails with "Failed to initialize property area: -1" because /dev tmpfs mount may depend on first stage.

6. **Stock image test**: stock Android 8.1 ARM64 image (GPT disk, not raw ext4) panics on SELinux. Our patched init with stock system.img: first stage mount fails (GPT format), property_init fails.

## Key findings
- Kernel is the same (stock kernel-ranchu, md5: 450156c7e17dbd8634b9eb51ffbab1f2)
- Mount returns 0 (success) in all cases
- stat() returns ENOENT even in same process after mount
- This suggests mount namespace or kernel-level issue, not init bug
- Stock image uses GPT disk format, our image uses raw ext4

## Next steps
- Try putting essential binaries directly in ramdisk /system
- Or try a different kernel with working mount propagation
