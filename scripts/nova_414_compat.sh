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