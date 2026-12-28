p='system/core/init/init.cpp'
s=open(p).read()
old='''    LOG(INFO) << "access plat_property_contexts: " << access("/system/etc/selinux/plat_property_contexts", F_OK) << " errno=" << errno;
'''
new='''    LOG(INFO) << "access plat_property_contexts: " << access("/system/etc/selinux/plat_property_contexts", F_OK) << " errno=" << errno;
    system("ls -la /system/etc/selinux/ 2>&1");
'''
assert old in s, 'old block not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
