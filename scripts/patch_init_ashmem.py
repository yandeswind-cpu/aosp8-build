p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    mkdir("/dev/__properties__", 0755);
    int tfd = open("/dev/__properties__/test", O_RDWR | O_CREAT, 0644);
    LOG(INFO) << "mkdir/open test: tfd=" << tfd << " errno=" << errno;
    if (tfd >= 0) close(tfd);
    property_init();
'''
assert old in s, 'property_init call not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
