p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    // Log /proc/misc and create /dev/ashmem if present (needed by property area).
    {
        FILE* f = fopen("/proc/misc", "r");
        if (f) {
            int minor;
            char name[64];
            while (fscanf(f, "%d %63s", &minor, name) == 2) {
                LOG(INFO) << "misc device: " << minor << " " << name;
                if (!strcmp(name, "ashmem")) {
                    mknod("/dev/ashmem", S_IFCHR | 0666, makedev(10, minor));
                    chmod("/dev/ashmem", 0666);
                    LOG(INFO) << "created /dev/ashmem minor " << minor;
                }
            }
            fclose(f);
        } else {
            LOG(ERROR) << "cannot open /proc/misc";
        }
    }
    property_init();
'''
assert old in s, 'property_init call not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
