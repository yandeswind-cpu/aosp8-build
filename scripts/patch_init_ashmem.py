p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    mkdir("/dev/__properties__", 0755);
    int tfd = open("/dev/__properties__/test2", O_RDWR | O_CREAT | O_EXCL, 0444);
    LOG(INFO) << "open: tfd=" << tfd << " errno=" << errno;
    if (tfd >= 0) {
        ftruncate(tfd, 131072);
        void* m = mmap(nullptr, 131072, PROT_READ | PROT_WRITE, MAP_SHARED, tfd, 0);
        LOG(INFO) << "mmap: " << m << " errno=" << errno;
        if (m != MAP_FAILED) munmap(m, 131072);
        close(tfd);
    }
    property_init();
'''
assert old in s, 'property_init call not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
