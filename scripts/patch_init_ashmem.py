p='system/core/init/init.cpp'
s=open(p).read()
old='    property_init();\n'
new='''    LOG(INFO) << "access /dev: " << access("/dev", W_OK) << " errno=" << errno;
    system("mkdir -p /dev/__properties__ 2>&1; touch /dev/__properties__/test 2>&1; ls -la /dev/__properties__/ 2>&1");
    property_init();
'''
assert old in s, 'property_init call not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
