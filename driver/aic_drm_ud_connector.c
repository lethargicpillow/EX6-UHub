// SPDX-License-Identifier: GPL-2.0-only
/*
 * Copyright (C) 2024-2026 ArtInChip Technology Co., Ltd.
 *
 * Authors: matteo <duanmt@artinchip.com>
 */

#include <linux/random.h>
#include <linux/scatterlist.h>
#include <crypto/akcipher.h>

#include <drm/drm_modeset_helper_vtables.h>
#include <drm/drm_atomic_state_helper.h>
#include <drm/drm_crtc_helper.h>
#include <drm/drm_probe_helper.h>
#include <drm/drm_edid.h>
#include <drm/drm_print.h>
#include <drm/drm_drv.h>

#include "aic_drm_ud_drv.h"
#include "aic_drm_ud_connector.h"

#define AIC_UD_COMM_DATA_LEN	256
#define AIC_UD_CON_TIMEOUT	msecs_to_jiffies(1000)

#define to_aic_con(c)	container_of(c,	struct aic_ud_drm_con, c)

/* Transfer a block data by bulk EP */
static int aic_ud_transfer(struct aic_ud_dev *ud, const char *data,
			   u32 offset, u32 len)
{
	struct urb *urb = NULL;

	if (unlikely(!len || len > ud->urbs.size)) {
		dev_err(&ud->udev->dev, "Invalid data length %d\n", len);
		return -EINVAL;
	}

	urb = aic_ud_get_urb(&ud->drm);
	if (!urb)
		return -1;

	memcpy(urb->transfer_buffer, data + offset, len);
	if (aic_ud_submit_urb(&ud->drm, urb, len))
		return 1; /* regard as once data lost */

	return 0;
}

static int aic_ud_send_frame_head(struct aic_ud_dev *ud, u32 len)
{
	static u32 frame_id;
	struct frame_head head = {0};

	head.s_magic  = FRAME_START_MAGIC;
	head.e_magic  = FRAME_START_MAGIC;
	head.length   = len;
	head.reserve1 = frame_id++;
	head.media_format = ud->dev_para.media_format;

	if (aic_ud_transfer(ud, (char *)&head, 0, sizeof(struct frame_head)))
		return -1;
	else
		return 0;
}

/* EX6 Native 2026-12-28: read-only aggregate USB submission counters.
 * A submission is neither a USB completion nor a panel refresh. */
#include <linux/moduleparam.h>
static atomic64_t ex6_submitted = ATOMIC64_INIT(0);
static atomic64_t ex6_bytes = ATOMIC64_INIT(0);
static atomic64_t ex6_failed = ATOMIC64_INIT(0);
static int ex6_count_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%lld\n",
			 (long long)atomic64_read(kp->arg));
}
static const struct kernel_param_ops ex6_count_ops = { .get = ex6_count_get };
module_param_cb(submitted, &ex6_count_ops, &ex6_submitted, 0444);
module_param_cb(payload_bytes, &ex6_count_ops, &ex6_bytes, 0444);
module_param_cb(failed, &ex6_count_ops, &ex6_failed, 0444);

/* Transfer one frame data */
int aic_ud_send_frame(struct aic_ud_dev *ud, void *buf, u32 size)
{
	int pos = 0;

	/* Transfer the whole FrameBuffer */
	if (aic_ud_send_frame_head(ud, size))
		goto failed;

	for (pos = 0; pos < size; pos += ud->urbs.size) {
		int len = min_t(int, ud->urbs.size, size - pos);

		if (aic_ud_transfer(ud, (char *)buf, pos, len))
			goto failed;
	}

	atomic64_add(size, &ex6_bytes);
	atomic64_inc(&ex6_submitted);
	return 0;
failed:
	atomic64_inc(&ex6_failed);
	return -1;
}

static int aic_ud_get_edid_block(void *data, u8 *buf, unsigned int block,
				 size_t len)
{
	struct aic_ud_dev *ud = data;

	memcpy(buf, ud->dev_para.edid, min_t(size_t, len, AIC_EDID_LENGTH));
	return 0;
}

int aic_ud_get_dev_para(struct aic_ud_dev *ud)
{
	struct aic_ud_dev_para *para = &ud->dev_para;
	int ret = 0;

	ret = usb_control_msg(ud->udev, usb_rcvctrlpipe(ud->udev, 0),
			      VENDOR_CMD0_GET_PARAMETER,
			      USB_DIR_IN | USB_TYPE_VENDOR | USB_RECIP_DEVICE,
			      0, 0,
			      para, sizeof(struct aic_ud_dev_para),
			      USB_CTRL_GET_TIMEOUT);
	if (ret < 0) {
		dev_err(&ud->udev->dev, "Failed to get device parameter\n");
		return ret;
	}

	return ret;
}

/* Keep command traffic inside the unplug barrier. Synchronous bulk I/O
 * guarantees no completion callback can outlive a timeout or connector. */
static int aic_ud_command(struct drm_device *dev, struct aic_ud_pkt *pkt, bool in)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	int ret, idx, actual = 0;
	unsigned int pipe;
	void *buf;

	if (!in && (!pkt->len || pkt->len > sizeof(pkt->data)))
		return -EINVAL;
	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;
	buf = kzalloc(sizeof(pkt->data), GFP_KERNEL);
	if (!buf) {
		ret = -ENOMEM;
		goto out;
	}
	if (!in)
		memcpy(buf, pkt->data, pkt->len);
	pipe = in ? usb_rcvbulkpipe(ud->udev, 1) : usb_sndbulkpipe(ud->udev, 1);
	mutex_lock(&ud->send_lock);
	ret = usb_bulk_msg(ud->udev, pipe, buf, in ? sizeof(pkt->data) : pkt->len,
			   &actual, 1000);
	mutex_unlock(&ud->send_lock);
	if (!ret && in) {
		pkt->len = actual;
		memcpy(pkt->data, buf, actual);
	}
	kfree(buf);
out:
	drm_dev_exit(idx);
	return ret;
}

int aic_ud_ioctl_send_data(struct drm_device *dev, void *data, struct drm_file *file)
{
	return aic_ud_command(dev, data, false);
}

int aic_ud_ioctl_recv_data(struct drm_device *dev, void *data, struct drm_file *file)
{
	return aic_ud_command(dev, data, true);
}

int aic_ud_ioctl_auth_pass(struct drm_device *dev, void *data,
			   struct drm_file *file_priv)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);

	WRITE_ONCE(ud->authenticated, true);
	return 0;
}

int aic_ud_ioctl_set_encode_type(struct drm_device *dev, void *data,
				 struct drm_file *file_priv)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_encode_type *type = data;
	int ret, idx;

	if (!drm_dev_enter(dev, &idx))
		return -ENODEV;
	ret = usb_control_msg(ud->udev, usb_sndctrlpipe(ud->udev, 0),
			      VENDOR_CMD4_SET_ENCODE_TYPE,
			      USB_DIR_OUT | USB_TYPE_VENDOR | USB_RECIP_DEVICE,
			      type->encode_type, type->yuv_format, NULL, 0,
			      USB_CTRL_SET_TIMEOUT);
	drm_dev_exit(idx);
	if (ret < 0) {
		DRM_ERROR("Failed to set encode type %u, YUV format %u. return %d\n",
			  type->encode_type, type->yuv_format, ret);
		return ret;
	}

	return 0;
}

static int aic_ud_get_modes(struct drm_connector *connector)
{
	struct aic_ud_drm_con *ud_con =	to_aic_con(connector);

	drm_connector_update_edid_property(connector, ud_con->edid);
	if (ud_con->edid)
		return drm_add_edid_modes(connector, ud_con->edid);
	return 0;
}

static enum drm_mode_status aic_ud_mode_valid(struct drm_connector *connector,
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 15, 0))
					     const struct drm_display_mode *mode)
#else
					     struct drm_display_mode *mode)
#endif
{
	struct aic_ud_dev *ud = to_aic_ud(connector->dev);
	struct aic_ud_dev_para *para = &ud->dev_para;

	if (mode->hdisplay != para->media_width ||
	    mode->vdisplay != para->media_height) {
		DRM_INFO("Mode %dx%d is not expected\n", mode->hdisplay, mode->vdisplay);
		// return MODE_BAD;
	}

	if (!ud->pixel_limit)
		return MODE_OK;

	if (mode->vdisplay * mode->hdisplay >= ud->pixel_limit)
		return MODE_VIRTUAL_Y;

	return MODE_OK;
}

static enum drm_connector_status aic_ud_detect(struct drm_connector *connector,
					       bool force)
{
	return connector_status_connected;
}

static void aic_ud_connector_destroy(struct drm_connector *connector)
{
	struct aic_ud_drm_con *ud_con = to_aic_con(connector);

	kfree(ud_con->edid);
	drm_connector_cleanup(connector);
	kfree(ud_con);
}

static const struct drm_connector_helper_funcs aic_ud_con_helper_funcs = {
	.get_modes = aic_ud_get_modes,
	.mode_valid = aic_ud_mode_valid,
};

static const struct drm_connector_funcs aic_ud_con_funcs = {
	.reset = drm_atomic_helper_connector_reset,
	.detect = aic_ud_detect,
	.fill_modes = drm_helper_probe_single_connector_modes,
	.destroy = aic_ud_connector_destroy,
	.atomic_duplicate_state = drm_atomic_helper_connector_duplicate_state,
	.atomic_destroy_state   = drm_atomic_helper_connector_destroy_state,
};

struct drm_connector *aic_ud_connector_init(struct drm_device *dev)
{
	struct aic_ud_dev *ud = to_aic_ud(dev);
	struct aic_ud_drm_con *ud_con;
	struct drm_connector *connector = NULL;
	int ret;

	ud_con = kzalloc(sizeof(struct aic_ud_drm_con), GFP_KERNEL);
	if (!ud_con)
		return ERR_PTR(-ENOMEM);

	connector = &ud_con->connector;
	ret = drm_connector_init(dev, connector, &aic_ud_con_funcs, DRM_MODE_CONNECTOR_VGA);
	if (ret) {
		kfree(ud_con);
		return ERR_PTR(ret);
	}
	drm_connector_helper_add(connector, &aic_ud_con_helper_funcs);

#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 11, 0))
	const struct drm_edid *drm_edid;

	drm_edid = drm_edid_read_custom(connector, aic_ud_get_edid_block, ud);
	if (drm_edid) {
		ud_con->edid = drm_edid_duplicate(drm_edid_raw(drm_edid));
		drm_edid_free(drm_edid);
	}
#else
	ud_con->edid = drm_do_get_edid(connector, aic_ud_get_edid_block, ud);
#endif
	if (!ud_con->edid) {
		drm_connector_cleanup(connector);
		kfree(ud_con);
		return ERR_PTR(-ENODEV);
	}
	connector->polled = DRM_CONNECTOR_POLL_HPD;
	return connector;
}
