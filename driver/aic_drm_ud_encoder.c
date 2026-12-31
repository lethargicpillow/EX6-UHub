// SPDX-License-Identifier: GPL-2.0-only
/*
 * Copyright (C) 2024-2026 ArtInChip Technology Co., Ltd.
 *
 * Authors: matteo <duanmt@artinchip.com>
 */

#include <linux/version.h>
#include <linux/completion.h>
#include <linux/dma-buf.h>
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(5, 18, 0))
#include <linux/iosys-map.h>
#elif (LINUX_VERSION_CODE >= KERNEL_VERSION(5, 11, 0))
#include <linux/dma-buf-map.h>
#endif

#include <drm/drm_drv.h>
#include <drm/drm_atomic_helper.h>
#include <drm/drm_crtc_helper.h>
#include <drm/drm_damage_helper.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_gem_framebuffer_helper.h>
#include <drm/drm_gem_shmem_helper.h>
#include <drm/drm_modeset_helper_vtables.h>
#include <drm/drm_vblank.h>
#include <drm/drm_print.h>

#include "aic_drm_ud_drv.h"

#include <drm/drm_file.h>
/*
 * EX6 0.7.2. KMS, the USB device and the renderer file have independent
 * lifetimes. Each cached framebuffer owns one GEM reference. Renderer
 * handles belong to the calling file, never to the KMS commit thread.
 */
struct aic_renderer {
	struct drm_gem_object *obj[2];
	u32 handle[2];
};

void aic_ud_postclose(struct drm_device *dev, struct drm_file *file)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_renderer *r = file->driver_priv;

	if (!r)
		return;
	mutex_lock(&ud->fb_lock);
	if (ud->renderer == r) {
		ud->renderer = NULL;
		ud->render_is_online = false;
		complete_all(&ud->wait_update_done);
	}
	mutex_unlock(&ud->fb_lock);
	/* DRM has already torn down this file's handle table. */
	drm_gem_object_put(r->obj[0]);
	drm_gem_object_put(r->obj[1]);
	kfree(r);
}

/* Caller holds fb_lock and a live ioctl reference to file. */
static int aic_ud_export_fb(struct aic_ud_dev *ud, struct drm_file *file,
			    struct aic_ud_gem_info *info)
{
	struct aic_renderer *r = file->driver_priv;
	int slot = ud->cur_fb_id;
	struct drm_gem_object *obj = ud->fb_obj[slot];
	struct drm_gem_object *old = r->obj[slot], *lookup;
	u32 handle;
	int ret;

	if (!obj)
		return -EAGAIN;
	*info = ud->fb_info[slot];
	if (old) {
		lookup = drm_gem_object_lookup(file, r->handle[slot]);
		if (lookup == old && old == obj) {
			drm_gem_object_put(lookup);
			info->handle = r->handle[slot];
			return 0;
		}
		if (lookup == old)
			drm_gem_handle_delete(file, r->handle[slot]);
		drm_gem_object_put(lookup);
		r->obj[slot] = NULL;
		drm_gem_object_put(old);
	}
	ret = drm_gem_handle_create(file, obj, &handle);
	if (ret)
		return ret;
	drm_gem_object_get(obj);
	r->obj[slot] = obj;
	r->handle[slot] = handle;
	info->handle = handle;
	return 0;
}

int aic_ud_ioctl_wait_update(struct drm_device *dev, void *data, struct drm_file *file)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	bool first;
	int idx, ret = -EAGAIN;

	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;

	mutex_lock(&ud->fb_lock);
	if (!file->driver_priv)
		file->driver_priv = kzalloc(sizeof(struct aic_renderer), GFP_KERNEL);
	if (!file->driver_priv) {
		ret = -ENOMEM;
		goto unlock;
	}
	if (ud->renderer && ud->renderer != file->driver_priv) {
		ret = -EBUSY;
		goto unlock;
	}
	ud->renderer = file->driver_priv;
	first = !ud->render_is_online;
	ud->render_is_online = true;
	if (!first || !ud->fb_obj[ud->cur_fb_id]) {
		mutex_unlock(&ud->fb_lock);
		if (!wait_for_completion_timeout(&ud->wait_update_start, HZ))
			goto out;
		mutex_lock(&ud->fb_lock);
	}
	ret = aic_ud_export_fb(ud, file, data);
unlock:
	mutex_unlock(&ud->fb_lock);
out:
	drm_dev_exit(idx);
	return ret;
}

int aic_ud_ioctl_update_done(struct drm_device *dev, void *data, struct drm_file *file)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	int idx, ret = -EBADF;

	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;
	mutex_lock(&ud->fb_lock);
	if (ud->renderer && ud->renderer == file->driver_priv) {
		complete(&ud->wait_update_done);
		ret = 0;
	}
	mutex_unlock(&ud->fb_lock);
	drm_dev_exit(idx);
	return ret;
}

static int aic_ud_send_object(struct aic_ud_dev *ud, struct drm_gem_object *obj,
			      u32 len)
{
	struct iosys_map map = { };
	int ret;

	if (!len || len > obj->size || len > INT_MAX)
		return -EINVAL;
	mutex_lock(&ud->send_lock);
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)
	ret = drm_gem_vmap(obj, &map);
#else
	ret = drm_gem_vmap_unlocked(obj, &map);
#endif
	if (!ret) {
		if (map.is_iomem || !map.vaddr)
			ret = -EIO;
		else
			ret = aic_ud_send_frame(ud, map.vaddr, len);
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 16, 0)
		drm_gem_vunmap(obj, &map);
#else
		drm_gem_vunmap_unlocked(obj, &map);
#endif
	}
	mutex_unlock(&ud->send_lock);
	return ret;
}

int aic_ud_ioctl_render_done(struct drm_device *dev, void *data, struct drm_file *file)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_gem_info *info = data;
	struct drm_gem_object *obj;
	int idx, ret = -EINVAL;

	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;
	obj = drm_gem_object_lookup(file, info->handle);
	if (obj) {
		if (!obj->import_attach)
			ret = aic_ud_send_object(ud, obj, info->size);
		drm_gem_object_put(obj);
	}
	drm_dev_exit(idx);
	return ret;
}

int aic_ud_ioctl_gem_create(struct drm_device *dev, void *data, struct drm_file *file)
{
	struct aic_ud_gem_info *info = data;
	struct drm_gem_shmem_object *shmem;
	int ret, idx;

	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;
	shmem = drm_gem_shmem_create(dev, info->size);
	if (IS_ERR(shmem)) {
		ret = PTR_ERR(shmem);
	} else {
		ret = drm_gem_handle_create(file, &shmem->base, &info->handle);
		if (!ret)
			info->offset = drm_vma_node_offset_addr(&shmem->base.vma_node);
		drm_gem_object_put(&shmem->base);
	}
	drm_dev_exit(idx);
	return ret;
}

int aic_ud_ioctl_gem_destroy(struct drm_device *dev, void *data, struct drm_file *file)
{
	struct aic_ud_gem_info *info = data;

	/* Release this file's handle. DRM owns the mapping and final free. */
	return drm_gem_handle_delete(file, info->handle);
}

/* All reads and replacements of the two slots are under fb_lock. */
static int aic_ud_record_cur_fb(struct aic_ud_dev *ud, struct drm_framebuffer *fb)
{
	struct drm_gem_object *obj = fb->obj[0], *old;
	int slot = ud->cur_fb_id, ret;
	struct aic_ud_gem_info info = {
		.width = fb->width, .height = fb->height, .pitch = fb->pitches[0],
		.flag = AIC_UD_FB_IS_CHANGED,
	};

	if (!obj || obj->dev != &ud->drm ||
	    check_mul_overflow(info.pitch, info.height, &info.size) ||
	    info.size > obj->size)
		return -EINVAL;
	if (ud->fb_obj[slot] != obj && ud->fb_obj[slot])
		slot ^= 1;
	old = ud->fb_obj[slot];
	if (old != obj) {
		ret = drm_gem_create_mmap_offset(obj);
		if (ret)
			return ret;
		drm_gem_object_get(obj);
		ud->fb_obj[slot] = obj;
		drm_gem_object_put(old);
	}
	info.offset = drm_vma_node_offset_addr(&obj->vma_node);
	ud->fb_info[slot] = info;
	ud->cur_fb_id = slot;
	return 0;
}

static int aic_ud_handle_damage(struct drm_framebuffer *fb)
{
	struct aic_ud_dev *ud = to_aic_ud(fb->dev);
	struct drm_gem_object *obj = fb->obj[0];
	bool notify;
	int ret;

	if (!obj)
		return -EINVAL;
	if (ud->dev_para.media_format != PIXEL_ENCODE_JPEG &&
	    ud->dev_para.media_format != PIXEL_ENCODE_H264) {
		if (obj->import_attach) {
			ret = dma_buf_begin_cpu_access(obj->import_attach->dmabuf, DMA_FROM_DEVICE);
			if (ret)
				return ret;
		}
		ret = aic_ud_send_object(ud, obj, ud->fb_size);
		if (obj->import_attach)
			dma_buf_end_cpu_access(obj->import_attach->dmabuf, DMA_FROM_DEVICE);
		return ret;
	}

	mutex_lock(&ud->fb_lock);
	ret = aic_ud_record_cur_fb(ud, fb);
	notify = !ret && ud->render_is_online && READ_ONCE(ud->authenticated);
	if (notify) {
		reinit_completion(&ud->wait_update_done);
		complete(&ud->wait_update_start);
	}
	mutex_unlock(&ud->fb_lock);
	if (notify && !wait_for_completion_timeout(&ud->wait_update_done, HZ / 2)) {
		mutex_lock(&ud->fb_lock);
		ud->render_is_online = false;
		try_wait_for_completion(&ud->wait_update_start);
		mutex_unlock(&ud->fb_lock);
	}
	return ret;
}

static const u32 aic_ud_pipe_formats[] = {
	DRM_FORMAT_XRGB8888,
	DRM_FORMAT_RGB565,
};

#if (LINUX_VERSION_CODE < KERNEL_VERSION(5, 8, 0))
static enum drm_mode_status
aic_ud_pipe_mode_valid(struct drm_crtc *crtc,
#else
static enum drm_mode_status
aic_ud_pipe_mode_valid(struct drm_simple_display_pipe *pipe,
#endif
		       const struct drm_display_mode *mode)
{
#if (LINUX_VERSION_CODE < KERNEL_VERSION(5, 8, 0))
	struct drm_device *dev = crtc->dev;
#else
	struct drm_device *dev = pipe->crtc.dev;
#endif
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_dev_para *para = &ud->dev_para;

	if (mode->hdisplay != para->media_width ||
	    mode->vdisplay != para->media_height) {
		DRM_INFO("Pipe mode %dx%d is not expected\n", mode->hdisplay, mode->vdisplay);
		// return MODE_BAD;
	}

	return MODE_OK;
}

static void aic_ud_pipe_enable(struct drm_simple_display_pipe *pipe,
			       struct drm_crtc_state *crtc_state,
			       struct drm_plane_state *plane_state)
{
	struct drm_framebuffer *fb = plane_state->fb;
	int idx;

	if (!fb || !drm_dev_enter(pipe->crtc.dev, &idx))
		return;

	aic_ud_set_power_state(to_aic_ud(pipe->crtc.dev), POWER_STATE_ENTER_D0);
	aic_ud_handle_damage(fb);
	drm_dev_exit(idx);
}

static void aic_ud_pipe_disable(struct drm_simple_display_pipe *pipe)
{
	int idx;

	if (!drm_dev_enter(pipe->crtc.dev, &idx))
		return;
	aic_ud_set_power_state(to_aic_ud(pipe->crtc.dev), POWER_STATE_EXIT_D0);
	drm_dev_exit(idx);
}

static void aic_ud_pipe_update(struct drm_simple_display_pipe *pipe,
			       struct drm_plane_state *old_plane_state)
{
	struct drm_plane_state *state = pipe->plane.state;
	struct drm_device *drm = pipe->crtc.dev;
	struct drm_framebuffer *fb = state->fb;
	struct drm_rect rect;
	int idx;

	if (!fb)
		return;

	if (!drm_dev_enter(drm, &idx))
		return;

	if (drm_atomic_helper_damage_merged(old_plane_state, state, &rect))
		aic_ud_handle_damage(fb);

	drm_dev_exit(idx);
}

static const
struct drm_simple_display_pipe_funcs aic_ud_pipe_funcs = {
	.mode_valid = aic_ud_pipe_mode_valid,
	.enable = aic_ud_pipe_enable,
	.disable = aic_ud_pipe_disable,
	.update = aic_ud_pipe_update,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(5, 11, 0))
	.prepare_fb = drm_gem_fb_simple_display_pipe_prepare_fb,
#endif
};

/*
 * Modesetting
 */

#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 17, 0))
static struct drm_framebuffer *
aic_ud_fb_create(struct drm_device *dev, struct drm_file *file,
		 const struct drm_format_info *info,
		 const struct drm_mode_fb_cmd2 *cmd)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_dev_para *para = &ud->dev_para;

	if (cmd->width != para->media_width || cmd->height != para->media_height)
		DRM_INFO("Create FB size: %dx%d\n", cmd->width, cmd->height);

	return drm_gem_fb_create_with_dirty(dev, file, info, cmd);
}
#else
static struct drm_framebuffer *
aic_ud_fb_create(struct drm_device *dev, struct drm_file *file,
		 const struct drm_mode_fb_cmd2 *cmd)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_dev_para *para = &ud->dev_para;

	if (cmd->width != para->media_width || cmd->height != para->media_height)
		DRM_INFO("Create FB size: %dx%d\n", cmd->width, cmd->height);

	return drm_gem_fb_create_with_dirty(dev, file, cmd);
}
#endif

static const struct drm_mode_config_funcs aic_ud_mode_funcs = {
	.fb_create = aic_ud_fb_create,
	.atomic_check  = drm_atomic_helper_check,
	.atomic_commit = drm_atomic_helper_commit,
};

int aic_ud_modeset_init(struct drm_device *dev)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_dev_para *para = &ud->dev_para;
	struct drm_connector *connector = NULL;
	int ret = 0;

	if (!para->media_width || !para->media_height) {
		DRM_ERROR("Invalid mode: w %d, h %d\n",
			  para->media_width, para->media_height);
		return -1;
	}

#if (LINUX_VERSION_CODE < KERNEL_VERSION(5, 8, 0))
	drm_mode_config_init(dev);
#else
	ret = drmm_mode_config_init(dev);
	if (ret)
		return ret;
#endif

	dev->mode_config.min_width = 0;
	dev->mode_config.min_height = 0;

	dev->mode_config.max_width = DISP_MAX_WIDTH;
	dev->mode_config.max_height = DISP_MAX_HEIGHT;

	dev->mode_config.prefer_shadow = 0;
	if (para->media_format == PIXEL_ENCODE_RGB565)
		dev->mode_config.preferred_depth = 16;
	else
		dev->mode_config.preferred_depth = 32;

	ud->stride = round_up(para->media_width, 64) * dev->mode_config.preferred_depth / 8;
	ud->fb_size = ud->stride * para->media_height;
	DRM_INFO("Create DRM %s card: w %d / %d, h %d, bpp %d, FB size %d\n",
		 para->media_format ? "ARGB888" : "RGB555",
		 para->media_width, ud->stride, para->media_height,
		 dev->mode_config.preferred_depth, ud->fb_size);

	dev->mode_config.funcs = &aic_ud_mode_funcs;

	connector = aic_ud_connector_init(dev);
	if (IS_ERR(connector))
		return PTR_ERR(connector);

	ret = drm_simple_display_pipe_init(dev, &ud->display_pipe,
					   &aic_ud_pipe_funcs,
					   aic_ud_pipe_formats,
					   ARRAY_SIZE(aic_ud_pipe_formats),
					   NULL, connector);
	if (ret)
		return ret;

	drm_plane_enable_fb_damage_clips(&ud->display_pipe.plane);

	init_completion(&ud->wait_update_start);
	init_completion(&ud->wait_update_done);
	mutex_init(&ud->send_lock);
	mutex_init(&ud->fb_lock);

	drm_mode_config_reset(dev);
	return 0;
}

int aic_ud_modeset_free(struct drm_device *dev)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);

	int i;

	mutex_lock(&ud->fb_lock);
	ud->render_is_online = false;
	for (i = 0; i < ARRAY_SIZE(ud->fb_obj); i++) {
		struct drm_gem_object *obj = ud->fb_obj[i];

		ud->fb_obj[i] = NULL;
		drm_gem_object_put(obj);
	}
	mutex_unlock(&ud->fb_lock);
	return 0;
}
