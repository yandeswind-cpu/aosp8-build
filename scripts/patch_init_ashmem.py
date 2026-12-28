p='system/core/init/init.cpp'
s=open(p).read()
old='''    int r1 = symlink("/etc/selinux/plat_property_contexts", "/system/etc/selinux/plat_property_contexts");
    int r2 = symlink("/etc/selinux/nonplat_property_contexts", "/system/etc/selinux/nonplat_property_contexts");
    LOG(INFO) << "symlink plat: " << r1 << " errno=" << errno;
'''
new='''    int r1 = symlink("/etc/selinux/plat_property_contexts", "/system/etc/selinux/plat_property_contexts");
    symlink("/etc/selinux/nonplat_property_contexts", "/system/etc/selinux/nonplat_property_contexts");
    LOG(INFO) << "symlink plat: " << r1 << " errno=" << errno;
'''
assert old in s, 'old block not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
