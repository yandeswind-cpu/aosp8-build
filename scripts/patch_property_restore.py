p='system/core/init/property_service.cpp'
s=open(p).read()
old='void property_init() {\n    // Skip property area init (ashmem unavailable in qemu virt).\n}'
new='void property_init() {\n    if (__system_property_area_init()) {\n        LOG(ERROR) << "Failed to initialize property area";\n        exit(1);\n    }\n}'
assert old in s, 'noop property_init not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('done')
