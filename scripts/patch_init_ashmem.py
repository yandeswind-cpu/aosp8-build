p='system/core/init/init.cpp'
s=open(p).read()
old='''    // Make SELinux property contexts available where bionic expects them.
    mkdir("/system/etc/selinux", 0755);
    symlink("/etc/selinux/plat_property_contexts", "/system/etc/selinux/plat_property_contexts");
    symlink("/etc/selinux/nonplat_property_contexts", "/system/etc/selinux/nonplat_property_contexts");
'''
new='''    // Make SELinux property contexts available where bionic expects them.
    mkdir("/system/etc/selinux", 0755);
    unlink("/system/etc/selinux/plat_property_contexts");
    unlink("/system/etc/selinux/nonplat_property_contexts");
    int r1 = symlink("/etc/selinux/plat_property_contexts", "/system/etc/selinux/plat_property_contexts");
    int r2 = symlink("/etc/selinux/nonplat_property_contexts", "/system/etc/selinux/nonplat_property_contexts");
    LOG(INFO) << "symlink plat: " << r1 << " errno=" << errno;
    LOG(INFO) << "access plat: " << access("/system/etc/selinux/plat_property_contexts", R_OK);
    LOG(INFO) << "stat /etc/selinux/plat_property_contexts: " << access("/etc/selinux/plat_property_contexts", R_OK);
'''
assert old in s, 'old block not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
