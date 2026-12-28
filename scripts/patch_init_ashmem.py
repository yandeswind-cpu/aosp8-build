p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    // Debug: check paths.
    LOG(INFO) << "access /system: " << access("/system", F_OK) << " errno=" << errno;
    LOG(INFO) << "access /system/etc: " << access("/system/etc", F_OK) << " errno=" << errno;
    LOG(INFO) << "access /system/etc/selinux: " << access("/system/etc/selinux", F_OK) << " errno=" << errno;
    LOG(INFO) << "access plat_property_contexts: " << access("/system/etc/selinux/plat_property_contexts", F_OK) << " errno=" << errno;
    struct stat st;
    if (stat("/system/etc/selinux/plat_property_contexts", &st) == 0) {
        LOG(INFO) << "stat size=" << st.st_size;
    } else {
        LOG(ERROR) << "stat failed errno=" << errno;
    }
    {
        DIR* d = opendir("/system/etc/selinux");
        if (d) {
            struct dirent* e;
            while ((e = readdir(d)) != nullptr) {
                LOG(INFO) << "selinux dir entry: " << e->d_name;
            }
            closedir(d);
        } else {
            LOG(ERROR) << "opendir failed errno=" << errno;
        }
    }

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
