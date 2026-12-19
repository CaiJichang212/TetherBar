#include "rndis_internal.h"

#include <stdio.h>
#include <string.h>

int rndis_usb_is_rndis_ctrl_class(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0xE0 && sub == 0x01 && proto == 0x03) ||
           (cls == 0x02 && sub == 0x02 && proto == 0xFF) ||
           (cls == 0xEF && sub == 0x04 && proto == 0x01) ||
           (cls == 0xEF && sub == 0x01 && proto == 0x01);
}

int rndis_usb_is_cdc_ncm_or_ecm(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0x02 && sub == 0x0D && proto == 0x00) ||
           (cls == 0x02 && sub == 0x06 && proto == 0x00);
}

int rndis_usb_is_adb(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0xFF && sub == 0x42 && proto == 0x01);
}

static int is_mtp_or_ptp(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0x06 && sub == 0x01 && proto == 0x01);
}

int rndis_usb_is_excluded_dock_vid(uint16_t vid) {
    switch (vid) {
    case 0x05AC: /* Apple (iPhone/iPad/Studio Display/USB Ethernet) */
    case 0x0BDA: /* Realtek */
    case 0x0B95: /* ASIX */
    case 0x0424: /* SMSC / Microchip */
    case 0x8086: /* Intel */
    case 0x0A5C: /* Broadcom */
    case 0x17E9: /* DisplayLink */
    case 0x2ECA: /* Aquantia / Marvell */
    case 0x050D: /* Belkin */
    case 0x2357: /* TP-Link */
    case 0x2188: /* CalDigit */
    case 0x2230: /* Plugable */
    case 0x14B0: /* StarTech */
        return 1;
    default:
        return 0;
    }
}

int rndis_usb_should_exclude_ncm_ecm(uint16_t vid, int has_android_companion) {
    /* Always exclude Apple devices (iPhone/iPad expose PTP 06/01/01 alongside USB Ethernet). */
    if (vid == 0x05AC) {
        return 1;
    }
    if (has_android_companion) {
        return 0;
    }
    return rndis_usb_is_excluded_dock_vid(vid);
}

static int is_cdc_data(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0x0A && sub == 0x00 && proto == 0x00);
}

static uint32_t compute_location_id(libusb_device *dev) {
    uint8_t ports[8];
    memset(ports, 0, sizeof(ports));
    int n = libusb_get_port_numbers(dev, ports, (int)sizeof(ports));
    uint32_t loc = ((uint32_t)libusb_get_bus_number(dev) << 24);
    if (n > 0) {
        for (int i = 0; i < n && i < 6; i++) {
            loc |= ((uint32_t)(ports[i] & 0x0Fu)) << (20 - i * 4);
        }
    } else {
        loc |= (uint32_t)libusb_get_device_address(dev);
    }
    return loc;
}

static const struct libusb_interface *find_interface_by_number(
    const struct libusb_config_descriptor *cfg,
    int if_num
) {
    for (uint8_t i = 0; i < cfg->bNumInterfaces; i++) {
        const struct libusb_interface *intf = &cfg->interface[i];
        if (intf->num_altsetting > 0 &&
            intf->altsetting[0].bInterfaceNumber == if_num) {
            return intf;
        }
    }
    return NULL;
}

static void extract_ctrl_ep(
    const struct libusb_interface *ctrl_intf,
    uint8_t *out_ep_intr_in
) {
    if (!ctrl_intf || !out_ep_intr_in) {
        return;
    }
    for (int a = 0; a < ctrl_intf->num_altsetting; a++) {
        const struct libusb_interface_descriptor *id = &ctrl_intf->altsetting[a];
        for (uint8_t e = 0; e < id->bNumEndpoints; e++) {
            const struct libusb_endpoint_descriptor *ep = &id->endpoint[e];
            uint8_t xfer = ep->bmAttributes & 0x03u;
            if ((ep->bEndpointAddress & 0x80u) && xfer == LIBUSB_TRANSFER_TYPE_INTERRUPT) {
                *out_ep_intr_in = ep->bEndpointAddress;
                return;
            }
        }
    }
}

static void extract_data_eps(
    const struct libusb_interface *data_intf,
    int *out_altsetting,
    uint8_t *out_bulk_in,
    uint8_t *out_bulk_out,
    uint16_t *out_bulk_out_mps
) {
    if (!data_intf) {
        return;
    }

    int chosen_alt = -1;
    /* Prefer alt 0 if it already has bulk endpoints; only switch to alt 1 if alt 0 has 0 endpoints */
    for (int a = 0; a < data_intf->num_altsetting; a++) {
        const struct libusb_interface_descriptor *id = &data_intf->altsetting[a];
        if (id->bAlternateSetting == 0 && id->bNumEndpoints > 0) {
            chosen_alt = a;
            break;
        }
    }
    if (chosen_alt < 0) {
        for (int a = 0; a < data_intf->num_altsetting; a++) {
            const struct libusb_interface_descriptor *id = &data_intf->altsetting[a];
            if (id->bAlternateSetting == 1 && id->bNumEndpoints > 0) {
                chosen_alt = a;
                break;
            }
        }
    }
    if (chosen_alt < 0) {
        for (int a = 0; a < data_intf->num_altsetting; a++) {
            const struct libusb_interface_descriptor *id = &data_intf->altsetting[a];
            if (id->bNumEndpoints > 0) {
                chosen_alt = a;
                break;
            }
        }
    }
    if (chosen_alt < 0) {
        return;
    }

    const struct libusb_interface_descriptor *id = &data_intf->altsetting[chosen_alt];
    if (out_altsetting) {
        *out_altsetting = (int)id->bAlternateSetting;
    }
    for (uint8_t e = 0; e < id->bNumEndpoints; e++) {
        const struct libusb_endpoint_descriptor *ep = &id->endpoint[e];
        uint8_t xfer = ep->bmAttributes & 0x03u;
        if (xfer != LIBUSB_TRANSFER_TYPE_BULK) {
            continue;
        }
        if (ep->bEndpointAddress & 0x80u) {
            if (out_bulk_in) *out_bulk_in = ep->bEndpointAddress;
        } else {
            if (out_bulk_out) *out_bulk_out = ep->bEndpointAddress;
            if (out_bulk_out_mps) *out_bulk_out_mps = ep->wMaxPacketSize;
        }
    }
}

static int inspect_device(
    libusb_device *dev,
    const struct libusb_device_descriptor *desc,
    rndis_usb_candidate_t *out_cand
) {
    memset(out_cand, 0, sizeof(*out_cand));
    out_cand->vid = desc->idVendor;
    out_cand->pid = desc->idProduct;
    out_cand->bus_number = libusb_get_bus_number(dev);
    out_cand->device_address = libusb_get_device_address(dev);
    out_cand->location_id = compute_location_id(dev);
    out_cand->ctrl_interface = -1;
    out_cand->data_interface = -1;
    out_cand->data_altsetting = 0;

    struct libusb_config_descriptor *cfg = NULL;
    if (libusb_get_active_config_descriptor(dev, &cfg) != 0 || !cfg) {
        return 0;
    }

    int found_rndis = 0;
    int found_ncm_ecm = 0;
    int has_adb = 0;
    int has_mtp = 0;

    for (uint8_t i = 0; i < cfg->bNumInterfaces; i++) {
        const struct libusb_interface *intf = &cfg->interface[i];
        for (int a = 0; a < intf->num_altsetting; a++) {
            const struct libusb_interface_descriptor *id = &intf->altsetting[a];
            if (rndis_usb_is_adb(id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol)) {
                has_adb = 1;
            }
            if (is_mtp_or_ptp(id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol)) {
                has_mtp = 1;
            }
        }
    }
    int has_android_companion = (has_adb || has_mtp);
    int exclude_ncm_ecm = rndis_usb_should_exclude_ncm_ecm(desc->idVendor, has_android_companion);

    /* Primary: libusb 1.0.29 native IAD API */
    struct libusb_interface_association_descriptor_array *iad_arr = NULL;
    if (libusb_get_active_interface_association_descriptors(dev, &iad_arr) == 0 && iad_arr) {
        for (int i = 0; i < iad_arr->length; i++) {
            const struct libusb_interface_association_descriptor *iad = &iad_arr->iad[i];
            if (rndis_usb_is_adb(iad->bFunctionClass, iad->bFunctionSubClass, iad->bFunctionProtocol)) {
                has_adb = 1;
                continue;
            }
            if (rndis_usb_is_cdc_ncm_or_ecm(iad->bFunctionClass, iad->bFunctionSubClass, iad->bFunctionProtocol)) {
                if (!exclude_ncm_ecm) {
                    found_ncm_ecm = 1;
                    out_cand->ctrl_interface = (int32_t)iad->bFirstInterface;
                    out_cand->is_native_ncm_ecm = 1;
                }
                continue;
            }
            if (rndis_usb_is_rndis_ctrl_class(iad->bFunctionClass, iad->bFunctionSubClass, iad->bFunctionProtocol) &&
                iad->bInterfaceCount >= 2) {
                int ctrl_if = (int)iad->bFirstInterface;
                int data_if = -1;
                for (int off = 1; off < (int)iad->bInterfaceCount; off++) {
                    const struct libusb_interface *cand_data = find_interface_by_number(cfg, ctrl_if + off);
                    if (!cand_data || cand_data->num_altsetting == 0) {
                        continue;
                    }
                    const struct libusb_interface_descriptor *id0 = &cand_data->altsetting[0];
                    if (rndis_usb_is_adb(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                        continue;
                    }
                    if (is_cdc_data(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                        data_if = (int)id0->bInterfaceNumber;
                        break;
                    }
                }
                if (data_if >= 0) {
                    const struct libusb_interface *ctrl_intf = find_interface_by_number(cfg, ctrl_if);
                    const struct libusb_interface *data_intf = find_interface_by_number(cfg, data_if);
                    uint8_t ep_intr = 0, ep_in = 0, ep_out = 0;
                    uint16_t out_mps = 0;
                    int alt = 0;
                    extract_ctrl_ep(ctrl_intf, &ep_intr);
                    extract_data_eps(data_intf, &alt, &ep_in, &ep_out, &out_mps);
                    if (ep_in != 0 && ep_out != 0) {
                        out_cand->ctrl_interface = ctrl_if;
                        out_cand->data_interface = data_if;
                        out_cand->data_altsetting = alt;
                        out_cand->ep_intr_in = ep_intr;
                        out_cand->ep_bulk_in = ep_in;
                        out_cand->ep_bulk_out = ep_out;
                        out_cand->bulk_out_max_packet = out_mps;
                        out_cand->is_native_ncm_ecm = 0;
                        found_rndis = 1;
                        break;
                    }
                }
            }
        }
        libusb_free_interface_association_descriptors(iad_arr);
    }

    /* Fallback: interface scan only if IAD array yielded neither RNDIS nor NCM/ECM */
    if (!found_rndis && !found_ncm_ecm) {
        int ctrl_if = -1;
        int data_if = -1;
        for (uint8_t i = 0; i < cfg->bNumInterfaces; i++) {
            const struct libusb_interface *intf = &cfg->interface[i];
            if (intf->num_altsetting == 0) {
                continue;
            }
            const struct libusb_interface_descriptor *id0 = &intf->altsetting[0];
            if (rndis_usb_is_adb(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                continue;
            }
            if (rndis_usb_is_cdc_ncm_or_ecm(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                if (!exclude_ncm_ecm) {
                    found_ncm_ecm = 1;
                    out_cand->ctrl_interface = (int32_t)id0->bInterfaceNumber;
                    out_cand->is_native_ncm_ecm = 1;
                }
                continue;
            }
            if (rndis_usb_is_rndis_ctrl_class(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                if (ctrl_if < 0) {
                    ctrl_if = (int)id0->bInterfaceNumber;
                }
            } else if (is_cdc_data(id0->bInterfaceClass, id0->bInterfaceSubClass, id0->bInterfaceProtocol)) {
                if (ctrl_if >= 0 && data_if < 0) {
                    data_if = (int)id0->bInterfaceNumber;
                }
            }
        }

        if (ctrl_if >= 0 && data_if >= 0) {
            const struct libusb_interface *ctrl_intf = find_interface_by_number(cfg, ctrl_if);
            const struct libusb_interface *data_intf = find_interface_by_number(cfg, data_if);
            uint8_t ep_intr = 0, ep_in = 0, ep_out = 0;
            uint16_t out_mps = 0;
            int alt = 0;
            extract_ctrl_ep(ctrl_intf, &ep_intr);
            extract_data_eps(data_intf, &alt, &ep_in, &ep_out, &out_mps);
            if (ep_in != 0 && ep_out != 0) {
                out_cand->ctrl_interface = ctrl_if;
                out_cand->data_interface = data_if;
                out_cand->data_altsetting = alt;
                out_cand->ep_intr_in = ep_intr;
                out_cand->ep_bulk_in = ep_in;
                out_cand->ep_bulk_out = ep_out;
                out_cand->bulk_out_max_packet = out_mps;
                out_cand->is_native_ncm_ecm = 0;
                found_rndis = 1;
            }
        }
    }

    libusb_free_config_descriptor(cfg);

    if (!found_rndis && !found_ncm_ecm) {
        if (!has_adb) {
            return 0;
        }
        /* Emit ADB-only Android candidate so HelperCoordinator can trigger/guide USB tethering. */
        out_cand->ctrl_interface = -1;
        out_cand->data_interface = -1;
        out_cand->is_native_ncm_ecm = 0;
    }

    /* Best-effort read-only string descriptors & kernel driver check (never claim interfaces) */
    libusb_device_handle *h = NULL;
    if (libusb_open(dev, &h) == 0 && h) {
        /* RED LINE: always auto_detach = 0 */
        (void)libusb_set_auto_detach_kernel_driver(h, 0);

        if (desc->iSerialNumber > 0) {
            unsigned char sbuf[128];
            int sr = libusb_get_string_descriptor_ascii(h, desc->iSerialNumber, sbuf, (int)sizeof(sbuf) - 1);
            if (sr > 0) {
                sbuf[sr] = '\0';
                strlcpy(out_cand->serial, (const char *)sbuf, sizeof(out_cand->serial));
            }
        }
        if (desc->iProduct > 0) {
            unsigned char pbuf[128];
            int pr = libusb_get_string_descriptor_ascii(h, desc->iProduct, pbuf, (int)sizeof(pbuf) - 1);
            if (pr > 0) {
                pbuf[pr] = '\0';
                strlcpy(out_cand->product, (const char *)pbuf, sizeof(out_cand->product));
            }
        }
        if (out_cand->ctrl_interface >= 0) {
            int active = libusb_kernel_driver_active(h, out_cand->ctrl_interface);
            out_cand->kernel_driver_active = (active == 1) ? 1 : 0;
        }
        libusb_close(h);
    }

    return 1;
}

int rndis_scan_candidates(
    rndis_usb_candidate_t *out_list,
    size_t max_count,
    size_t *out_count
) {
    if (!out_count || (max_count > 0 && !out_list)) {
        return RNDIS_ERR_INVALID_ARG;
    }
    *out_count = 0;

    libusb_context *ctx = NULL;
    if (libusb_init(&ctx) != 0 || !ctx) {
        return RNDIS_ERR_USB;
    }

    libusb_device **devs = NULL;
    ssize_t cnt = libusb_get_device_list(ctx, &devs);
    if (cnt < 0) {
        libusb_exit(ctx);
        return RNDIS_ERR_USB;
    }

    size_t found = 0;
    for (ssize_t i = 0; i < cnt && found < max_count; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(devs[i], &desc) != 0) {
            continue;
        }
        rndis_usb_candidate_t cand;
        if (inspect_device(devs[i], &desc, &cand)) {
            out_list[found++] = cand;
        }
    }

    if (devs) {
        libusb_free_device_list(devs, 1);
    }
    libusb_exit(ctx);
    *out_count = found;
    return RNDIS_OK;
}

int rndis_usb_open_and_claim(
    libusb_context *ctx,
    const rndis_usb_candidate_t *target,
    libusb_device_handle **out_handle,
    rndis_usb_candidate_t *out_resolved
) {
    if (!ctx || !target || !out_handle || !out_resolved) {
        return RNDIS_ERR_INVALID_ARG;
    }
    *out_handle = NULL;

    libusb_device **devs = NULL;
    ssize_t cnt = libusb_get_device_list(ctx, &devs);
    if (cnt < 0) {
        return RNDIS_ERR_USB;
    }

    libusb_device *matched = NULL;
    rndis_usb_candidate_t resolved;
    memset(&resolved, 0, sizeof(resolved));

    for (ssize_t i = 0; i < cnt; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(devs[i], &desc) != 0) {
            continue;
        }
        if (desc.idVendor != target->vid || desc.idProduct != target->pid) {
            continue;
        }
        uint8_t bus = libusb_get_bus_number(devs[i]);
        uint8_t addr = libusb_get_device_address(devs[i]);
        uint32_t loc = compute_location_id(devs[i]);

        int match = 0;
        if (target->bus_number != 0 && target->device_address != 0) {
            match = (bus == target->bus_number && addr == target->device_address);
        } else if (target->location_id != 0) {
            match = (loc == target->location_id);
        } else {
            match = 1;
        }
        if (!match) {
            continue;
        }

        if (inspect_device(devs[i], &desc, &resolved)) {
            if (resolved.is_native_ncm_ecm || resolved.ctrl_interface < 0 || resolved.data_interface < 0) {
                continue;
            }
            matched = devs[i];
            libusb_ref_device(matched);
            break;
        }
    }

    libusb_free_device_list(devs, 1);

    if (!matched) {
        return RNDIS_ERR_NO_DEVICE;
    }

    libusb_device_handle *h = NULL;
    int r = libusb_open(matched, &h);
    libusb_unref_device(matched);
    if (r != 0 || !h) {
        return RNDIS_ERR_USB;
    }

    /* RED LINE: strictly auto_detach = 0; never set_configuration or reset_device */
    (void)libusb_set_auto_detach_kernel_driver(h, 0);

    int active = libusb_kernel_driver_active(h, resolved.ctrl_interface);
    if (active == 1) {
        libusb_close(h);
        return RNDIS_ERR_BUSY_KERNEL_DRIVER;
    }

    r = libusb_claim_interface(h, resolved.ctrl_interface);
    if (r != 0) {
        libusb_close(h);
        return (r == LIBUSB_ERROR_BUSY) ? RNDIS_ERR_BUSY_KERNEL_DRIVER : RNDIS_ERR_USB;
    }

    r = libusb_claim_interface(h, resolved.data_interface);
    if (r != 0) {
        (void)libusb_release_interface(h, resolved.ctrl_interface);
        libusb_close(h);
        return (r == LIBUSB_ERROR_BUSY) ? RNDIS_ERR_BUSY_KERNEL_DRIVER : RNDIS_ERR_USB;
    }

    /* Switch Data altsetting 1 only when alt 0 had 0 endpoints */
    if (resolved.data_altsetting != 0) {
        r = libusb_set_interface_alt_setting(h, resolved.data_interface, resolved.data_altsetting);
        if (r != 0) {
            (void)libusb_release_interface(h, resolved.data_interface);
            (void)libusb_release_interface(h, resolved.ctrl_interface);
            libusb_close(h);
            return RNDIS_ERR_USB;
        }
    }

    *out_handle = h;
    *out_resolved = resolved;
    return RNDIS_OK;
}

void rndis_usb_release_and_close(
    libusb_device_handle *handle,
    int ctrl_if,
    int data_if,
    int claimed_ctrl,
    int claimed_data
) {
    if (!handle) {
        return;
    }
    if (claimed_data && data_if >= 0) {
        (void)libusb_release_interface(handle, data_if);
    }
    if (claimed_ctrl && ctrl_if >= 0) {
        (void)libusb_release_interface(handle, ctrl_if);
    }
    libusb_close(handle);
}
