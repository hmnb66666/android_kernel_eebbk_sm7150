#!/usr/bin/env bash
# SukiSU Nova builtin - Linux 4.14 compatibility shims (applied in CI after copying Nova kernel/)
set -e
cd "$(dirname "$0")/.."
K=drivers/kernelsu

# 1) kpm.c: 4.14 access_ok() takes 3 args -> use Nova's ksu_access_ok()
sed -i 's/access_ok(u64_to_user_ptr(cmd.result_code), sizeof(result))/ksu_access_ok(u64_to_user_ptr(cmd.result_code), sizeof(result))/' $K/extension/kpm/kpm.c

# 2) sulog/event.c: strncpy_from_user_nofault() is 5.x+ -> fall back to strncpy_from_user()
# (removed) event.c raw strncpy_from_user_nofault is handled via #define in kernel_compat.h below

# 3) drop 5.x-only static_call header include
sed -i '/#include <linux\/static_call.h>/d' $K/kernel_includes.h

# 4) add compat fallbacks into kernel_compat.h (before final #endif)
python3 - <<'PY'
p='drivers/kernelsu/kernel_compat.h'
s=open(p,encoding='utf-8').read()
if 'ksu_nova_kvcalloc' not in s:
    add = '''
#ifndef kvcalloc
#include <linux/mm.h>
static inline void *ksu_nova_kvcalloc(size_t n, size_t size, gfp_t flags)
{
	void *p = kvmalloc(n * size, flags);
	if (p)
		memset(p, 0, n * size);
	return p;
}
#define kvcalloc(n, size, flags) ksu_nova_kvcalloc(n, size, flags)
#endif

#ifndef strncpy_from_user_nofault
#define strncpy_from_user_nofault strncpy_from_user
#endif

'''
    idx = s.rstrip().rfind('#endif')
    s = s[:idx] + add + s[idx:]
    open(p,'w',encoding='utf-8').write(s)
    print('kernel_compat.h patched')
else:
    print('already patched')
PY
echo "nova_414_compat done"

# 5) our SUSFS (v2.4.0-sm7150) lacks susfs_add_sus_avd_allowed_by_type() that newer SukiSU Nova expects -> stub it
python3 - <<'PY'
p='drivers/kernelsu/selinux/sepolicy.c'
s=open(p,encoding='utf-8').read()
old='extern int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u16 type, u32 orig_avd_allowed);'
new='static inline int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u16 type, u32 orig_avd_allowed)\n{\n\t(void)s_type; (void)t_type; (void)type; (void)orig_avd_allowed;\n\treturn 0;\n}'
if old in s:
    s=s.replace(old,new)
    open(p,'w',encoding='utf-8').write(s)
    print('sepolicy sus_avd stub added')
else:
    print('sepolicy extern not found or already patched')
PY

# 6) avoid LLD R_AARCH64_LDST32_ABS_LO12_NC alignment error: plain access for ksu_original_types_* in sepolicy.c
python3 - <<'PY'
import re
p='drivers/kernelsu/selinux/sepolicy.c'
s=open(p,encoding='utf-8').read()
s2=re.sub(r'READ_ONCE\((ksu_original_types_\w+)\)', r'\1', s)
s2=re.sub(r'WRITE_ONCE\((ksu_original_types_\w+),\s*([^)]+)\)', r'\1 = \2', s2)
if s2!=s:
    open(p,'w',encoding='utf-8').write(s2)
    print('sepolicy READ_ONCE patch applied')
else:
    print('sepolicy READ_ONCE patch: no change')
PY

# 7) diagnostic: convert all remaining READ_ONCE/WRITE_ONCE in Nova to plain access (avoid LLD LDST32 alignment check)
python3 - <<'PY'
import re, os
root='drivers/kernelsu'
changed=[]
for dp,_,fns in os.walk(root):
    if '/include/uapi' in dp.replace('\\','/'): continue
    for fn in fns:
        if not fn.endswith(('.c','.h')): continue
        p=os.path.join(dp,fn)
        s=open(p,encoding='utf-8',errors='ignore').read(); o=s
        s=s.replace('READ_ONCE(ksu_sulog_get_queue()->closed)','ksu_sulog_get_queue()->closed')
        s=re.sub(r'\bREAD_ONCE\(([^()]+)\)', r'(\1)', s)
        s=re.sub(r'\bWRITE_ONCE\(([^,]+),\s*(.+?)\);', r'\1 = \2;', s)
        if s!=o:
            open(p,'w',encoding='utf-8').write(s); changed.append(p)
print('plain READ/WRITE patched:', len(changed), changed)
PY