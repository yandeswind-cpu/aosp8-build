p='system/core/init/property_service.cpp'
s=open(p).read()
old='''void property_init() {
    if (__system_property_area_init()) {
        LOG(ERROR) << "Failed to initialize property area";
        exit(1);
    }
}'''
new='''void property_init() {
    int r = __system_property_area_init();
    if (r != 0 && r != -2) {
        LOG(ERROR) << "Failed to initialize property area: " << r;
        exit(1);
    }
    LOG(INFO) << "property area init returned " << r;
}'''
assert old in s, 'property_init not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
