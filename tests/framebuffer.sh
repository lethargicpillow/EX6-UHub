#!/bin/bash
# Compile the production cache functions against a refcounting DRM test double.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
src=driver/aic_drm_ud_encoder.c
if grep -E 'drm_gem_free_mmap_offset|drm_gem_shmem_free\(|ud->dfile|obj->dma_buf[[:space:]]*=' "$src";then exit 1;fi
for module in modules/*/aic_drm_ud.ko; do
    nm -u "$module" > "$tmp/symbols"
    ! grep -w drm_gem_free_mmap_offset "$tmp/symbols" || exit 1
    grep -w drm_gem_handle_delete "$tmp/symbols" >/dev/null
    strings "$module" > "$tmp/modinfo"
    grep -qx version=0.7.2 "$tmp/modinfo"
    grep -F "vermagic=$(basename "$(dirname "$module")") " "$tmp/modinfo" >/dev/null
done
cat > "$tmp/main.c" <<'C'
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <errno.h>
#include <assert.h>
#include <stdio.h>
typedef uint32_t u32;
struct drm_device {int placeholder;};
struct drm_gem_object {struct drm_device *dev; int refs; int vma_node; u32 size;};
struct drm_framebuffer {struct drm_gem_object *obj[1]; u32 width,height,pitches[1];};
struct drm_file {void *driver_priv; struct drm_gem_object *table[4];};
struct aic_ud_gem_info {u32 width,height,pitch,size,flag,handle,offset;};
struct aic_ud_dev {struct drm_device drm; struct drm_gem_object *fb_obj[2];
    struct aic_ud_gem_info fb_info[2]; int cur_fb_id; void *renderer; bool render_is_online;};
#define to_aic_ud(d) ((struct aic_ud_dev *)(d))
#define mutex_lock(p) ((void)0)
#define mutex_unlock(p) ((void)0)
#define complete_all(p) ((void)0)
#define ARRAY_SIZE(x) ((int)(sizeof(x)/sizeof(*x)))
#define AIC_UD_FB_IS_CHANGED 1
#define check_mul_overflow __builtin_mul_overflow
#define drm_vma_node_offset_addr(p) (*(p))
#define kfree free
static int live,fail;
static int drm_gem_create_mmap_offset(struct drm_gem_object *o){assert(o->refs>0);return fail?-ENOMEM:0;}
static void drm_gem_object_get(struct drm_gem_object *o){assert(o&&o->refs>0);++o->refs;}
static void drm_gem_object_put(struct drm_gem_object *o){
    if(o){assert(o->refs>0);if(!--o->refs){free(o);--live;}}
}
static struct drm_gem_object *drm_gem_object_lookup(struct drm_file *f,u32 h){
    if(f->table[h])drm_gem_object_get(f->table[h]);
    return f->table[h];
}
static int drm_gem_handle_create(struct drm_file *f,struct drm_gem_object *o,u32 *h){
    for(*h=1;*h<4;++*h)if(!f->table[*h]){f->table[*h]=o;drm_gem_object_get(o);return 0;}
    return -ENOMEM;
}
static void drm_gem_handle_delete(struct drm_file *f,u32 h){
    drm_gem_object_put(f->table[h]);f->table[h]=NULL;
}
C
sed -n '/^struct aic_renderer {/,/^int aic_ud_ioctl_wait_update/{ /^int aic_ud_ioctl_wait_update/!p; }
 /^static int aic_ud_record_cur_fb(/,/^}/p
 /^int aic_ud_modeset_free(/,/^}/p' "$src" >> "$tmp/main.c"
cat >> "$tmp/main.c" <<'C'
static void close_file(struct aic_ud_dev *ud, struct drm_file *f){
    for(int h=1;h<4;h++)drm_gem_handle_delete(f,h);
    aic_ud_postclose(&ud->drm,f);f->driver_priv=NULL;
}
int main(void){
    struct aic_ud_dev ud={0};struct drm_file f={0};
    for(int i=1;i<=100000;i++){
        struct drm_gem_object *o=malloc(sizeof(*o));
        *o=(struct drm_gem_object){&ud.drm,1,i,4608000};++live;
        struct drm_framebuffer fb={{o},1600,720,{6400}};
        fail=i%31==0;
        struct drm_gem_object *prev=ud.fb_obj[ud.cur_fb_id];
        int rc=aic_ud_record_cur_fb(&ud,&fb);
        drm_gem_object_put(o); /* KWin releases its last ref before WAIT_UPDATE */
        if(fail){assert(rc==-ENOMEM&&ud.fb_obj[ud.cur_fb_id]==prev);continue;}
        assert(!rc);
        if(i<100 || i%7==0)continue; /* renderer offline / dropped frames */
        if(!f.driver_priv)ud.renderer=f.driver_priv=calloc(1,sizeof(struct aic_renderer));
        struct aic_ud_gem_info info;
        assert(!aic_ud_export_fb(&ud,&f,&info));
        assert(info.offset==(u32)i&&info.size==4608000&&f.table[info.handle]==o);
        if(i%11==0)drm_gem_handle_delete(&f,info.handle);
        assert(!aic_ud_export_fb(&ud,&f,&info));
        assert(f.table[info.handle]==o);
        if(i%17==0)close_file(&ud,&f);
        assert(live<=4);
    }
    aic_ud_modeset_free(&ud.drm);
    close_file(&ud,&f);
    assert(!live);
    puts("PASS: 100000 framebuffer replacements, offline frames, failed offsets, renderer close and unplug");
}
C
cc -std=c11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -no-pie "$tmp/main.c" -o "$tmp/test"
"$tmp/test"
