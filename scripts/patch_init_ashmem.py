p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    // Make SELinux property contexts available where bionic expects them.
    mkdir("/system/etc/selinux", 0755);
    unlink("/system/etc/selinux/plat_property_contexts");
    unlink("/system/etc/selinux/nonplat_property_contexts");
    int r1 = symlink("/etc/selinux/plat_property_contexts", "/system/etc/selinux/plat_property_contexts");
    int r2 = symlink("/etc/selinux/nonplat_property_contexts", "/system/etc/selinux/nonplat_property_contexts");
    LOG(INFO) << "symlink plat: " << r1 << " errno=" << errno;
    LOG(INFO) << "access plat: " << access("/system/etc/selinux/plat_property_contexts", R_OK);
    LOG(INFO) << "access /etc plat: " << access("/etc/selinux/plat_property_contexts", R_OK);

    // Create /dev/ashmem if present (needed by property area).
    {
        FILE* f = fopen("/proc/misc", "r");
        if (f) {
            int minor;
            char name[64];
            while (fscanf(f, "%d %63s", &minor, name) == 2) {
                if (!strcmp(name, "ashmem")) {
                    mknod("/dev/ashmem", S_IFCHR | 0666, makedev(10, minor));
                    chmod("/dev/ashmem", 0666);
                }
            }
            fclose(f);
        }
    }
    {
        int fd = open("/dev/ashmem", O_RDWR);
        LOG(INFO) << "open /dev/ashmem: fd=" << fd << " errno=" << errno;
        if (fd >= 0) close(fd);
    }
    property_init();
'''
assert old in s, 'property_init call not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
