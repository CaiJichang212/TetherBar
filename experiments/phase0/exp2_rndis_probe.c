#include <libusb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RNDIS_MSG_PACKET        0x00000001u
#define RNDIS_MSG_INIT          0x00000002u
#define RNDIS_MSG_INIT_CMPLT    0x80000002u
#define RNDIS_MSG_HALT          0x00000003u
#define RNDIS_MSG_QUERY         0x00000004u
#define RNDIS_MSG_QUERY_CMPLT   0x80000004u
#define RNDIS_MSG_INDICATE      0x00000007u

#define OID_802_3_PERMANENT_ADDRESS 0x01010101u

#define CDC_SEND_ENCAPSULATED_COMMAND 0x00
#define CDC_GET_ENCAPSULATED_RESPONSE 0x01

static uint32_t get_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static void put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xff);
    p[1] = (uint8_t)((v >> 8) & 0xff);
    p[2] = (uint8_t)((v >> 16) & 0xff);
    p[3] = (uint8_t)((v >> 24) & 0xff);
}

static int is_rndis_ctrl(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0xE0 && sub == 0x01 && proto == 0x03) ||
           (cls == 0x02 && sub == 0x02 && proto == 0xFF) ||
           (cls == 0xEF && sub == 0x04 && proto == 0x01) ||
           (cls == 0xEF && sub == 0x01 && proto == 0x01);
}

static int is_cdc_ncm_or_ecm(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0x02 && sub == 0x0D && proto == 0x00) ||
           (cls == 0x02 && sub == 0x06 && proto == 0x00);
}

static int is_adb(uint8_t cls, uint8_t sub, uint8_t proto) {
    return (cls == 0xFF && sub == 0x42 && proto == 0x01);
}

static void dump_iads(const uint8_t *extra, int extra_len) {
    int i = 0;
    while (i + 1 < extra_len) {
        uint8_t len = extra[i];
        uint8_t type = extra[i + 1];
        if (len == 0 || i + len > extra_len) break;
        if (type == 0x0B && len >= 8) {
            printf("    [IAD] firstIf=%u count=%u class=0x%02x sub=0x%02x proto=0x%02x\n",
                   extra[i + 2], extra[i + 3], extra[i + 4], extra[i + 5], extra[i + 6]);
        }
        i += len;
    }
}

static int rndis_send_cmd(libusb_device_handle *h, uint8_t ctrl_if, const uint8_t *buf, uint16_t len) {
    return libusb_control_transfer(h, 0x21, CDC_SEND_ENCAPSULATED_COMMAND, 0, ctrl_if,
                                   (unsigned char *)buf, len, 2000);
}

static int rndis_get_resp(libusb_device_handle *h, uint8_t ctrl_if, uint8_t *buf, uint16_t max_len, uint32_t expected_type) {
    for (int attempt = 0; attempt < 8; attempt++) {
        int r = libusb_control_transfer(h, 0xA1, CDC_GET_ENCAPSULATED_RESPONSE, 0, ctrl_if,
                                        buf, max_len, 2000);
        if (r < 0) return r;
        if (r < 8) continue;
        uint32_t mtype = get_le32(buf);
        if (mtype == RNDIS_MSG_INDICATE) {
            printf("    [RNDIS] Skipping INDICATE_STATUS_MSG (%d bytes)\n", r);
            continue;
        }
        if (mtype == expected_type) return r;
        printf("    [RNDIS] Unexpected msgType=0x%08x (%d bytes)\n", mtype, r);
    }
    return LIBUSB_ERROR_TIMEOUT;
}

static void probe_rndis_device(libusb_device *dev, const struct libusb_device_descriptor *desc) {
    struct libusb_config_descriptor *cfg = NULL;
    if (libusb_get_active_config_descriptor(dev, &cfg) != 0 || !cfg) {
        printf("  [WARN] Could not get active config descriptor\n");
        return;
    }

    printf("  bConfigurationValue=%u bNumInterfaces=%u\n", cfg->bConfigurationValue, cfg->bNumInterfaces);
    if (cfg->extra && cfg->extra_length > 0) dump_iads(cfg->extra, cfg->extra_length);

    int ctrl_if = -1, data_if = -1, data_alt = 0;
    int saw_ncm_ecm = 0;

    for (uint8_t i = 0; i < cfg->bNumInterfaces; i++) {
        const struct libusb_interface *intf = &cfg->interface[i];
        for (int a = 0; a < intf->num_altsetting; a++) {
            const struct libusb_interface_descriptor *id = &intf->altsetting[a];
            printf("  IF %u alt %u: class=0x%02x sub=0x%02x proto=0x%02x eps=%u",
                   id->bInterfaceNumber, id->bAlternateSetting,
                   id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol,
                   id->bNumEndpoints);
            if (is_adb(id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol))
                printf(" [ADB]");
            else if (is_rndis_ctrl(id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol)) {
                printf(" [RNDIS-CTRL]");
                if (ctrl_if < 0) ctrl_if = id->bInterfaceNumber;
            } else if (is_cdc_ncm_or_ecm(id->bInterfaceClass, id->bInterfaceSubClass, id->bInterfaceProtocol)) {
                printf(" [CDC-NCM/ECM]");
                saw_ncm_ecm = 1;
            } else if (id->bInterfaceClass == 0x0A && id->bInterfaceSubClass == 0x00 && id->bInterfaceProtocol == 0x00) {
                printf(" [CDC-DATA]");
                if (ctrl_if >= 0 && data_if < 0) {
                    data_if = id->bInterfaceNumber;
                    data_alt = id->bAlternateSetting;
                } else if (data_if == id->bInterfaceNumber && id->bNumEndpoints > 0 && data_alt == 0) {
                    data_alt = id->bAlternateSetting;
                }
            }
            printf("\n");
            if (id->extra && id->extra_length > 0) dump_iads(id->extra, id->extra_length);
            for (uint8_t e = 0; e < id->bNumEndpoints; e++) {
                const struct libusb_endpoint_descriptor *ep = &id->endpoint[e];
                printf("    EP 0x%02x (%s %s) maxPacket=%u interval=%u\n",
                       ep->bEndpointAddress,
                       (ep->bEndpointAddress & 0x80) ? "IN" : "OUT",
                       (ep->bmAttributes & 3) == 2 ? "BULK" : ((ep->bmAttributes & 3) == 3 ? "INTR" : "OTHER"),
                       ep->wMaxPacketSize, ep->bInterval);
            }
        }
    }

    libusb_free_config_descriptor(cfg);

    if (saw_ncm_ecm && ctrl_if < 0) {
        printf("  [INFO] Native CDC-NCM/ECM detected. Not claiming interface.\n");
        return;
    }
    if (ctrl_if < 0 || data_if < 0) {
        printf("  [INFO] No RNDIS Control+Data pair found (VID=0x%04x PID=0x%04x).\n",
               desc->idVendor, desc->idProduct);
        return;
    }

    printf("  [RNDIS] Attempting handshake on ctrl_if=%d data_if=%d (preferred alt=%d)...\n",
           ctrl_if, data_if, data_alt);
    libusb_device_handle *h = NULL;
    int r = libusb_open(dev, &h);
    if (r < 0) {
        printf("  [ERR] libusb_open failed: %s\n", libusb_error_name(r));
        return;
    }
    libusb_set_auto_detach_kernel_driver(h, 1);

    int claimed_ctrl = 0, claimed_data = 0;
    if ((r = libusb_claim_interface(h, ctrl_if)) < 0) {
        printf("  [ERR] claim ctrl_if %d failed: %s\n", ctrl_if, libusb_error_name(r));
        goto out;
    }
    claimed_ctrl = 1;
    if ((r = libusb_claim_interface(h, data_if)) < 0) {
        printf("  [ERR] claim data_if %d failed: %s\n", data_if, libusb_error_name(r));
        goto out;
    }
    claimed_data = 1;

    if (data_alt != 0) {
        if ((r = libusb_set_interface_alt_setting(h, data_if, data_alt)) < 0) {
            printf("  [WARN] set_interface_alt_setting(%d, %d) failed: %s\n",
                   data_if, data_alt, libusb_error_name(r));
        }
    }

    /* INITIALIZE_MSG */
    uint8_t init_msg[24];
    memset(init_msg, 0, sizeof(init_msg));
    put_le32(init_msg + 0, RNDIS_MSG_INIT);
    put_le32(init_msg + 4, 24);
    put_le32(init_msg + 8, 1);      /* RequestId */
    put_le32(init_msg + 12, 1);     /* MajorVersion */
    put_le32(init_msg + 16, 0);     /* MinorVersion */
    put_le32(init_msg + 20, 32768); /* host_max_transfer_size */

    r = rndis_send_cmd(h, (uint8_t)ctrl_if, init_msg, sizeof(init_msg));
    if (r < 0) {
        printf("  [ERR] SEND INITIALIZE_MSG failed: %s\n", libusb_error_name(r));
        goto halt;
    }

    uint8_t resp[1024];
    r = rndis_get_resp(h, (uint8_t)ctrl_if, resp, sizeof(resp), RNDIS_MSG_INIT_CMPLT);
    if (r < 52) {
        printf("  [ERR] GET INITIALIZE_CMPLT failed or short: r=%d (%s)\n",
               r, r < 0 ? libusb_error_name(r) : "short");
        goto halt;
    }
    printf("  [OK] INITIALIZE_CMPLT (%d bytes):\n", r);
    printf("       Status                = 0x%08x\n", get_le32(resp + 12));
    printf("       Version               = %u.%u\n", get_le32(resp + 16), get_le32(resp + 20));
    printf("       DeviceFlags           = 0x%08x\n", get_le32(resp + 24));
    printf("       Medium                = %u\n", get_le32(resp + 28));
    printf("       MaxPacketsPerTransfer = %u\n", get_le32(resp + 32));
    printf("       MaxTransferSize       = %u\n", get_le32(resp + 36));
    printf("       PacketAlignmentFactor = %u\n", get_le32(resp + 40));

    /* QUERY OID_802_3_PERMANENT_ADDRESS */
    uint8_t qmsg[28];
    memset(qmsg, 0, sizeof(qmsg));
    put_le32(qmsg + 0, RNDIS_MSG_QUERY);
    put_le32(qmsg + 4, 28);
    put_le32(qmsg + 8, 2);                           /* RequestId */
    put_le32(qmsg + 12, OID_802_3_PERMANENT_ADDRESS);
    put_le32(qmsg + 16, 0);                          /* InformationBufferLength */
    put_le32(qmsg + 20, 20);                         /* InformationBufferOffset */
    put_le32(qmsg + 24, 0);

    r = rndis_send_cmd(h, (uint8_t)ctrl_if, qmsg, sizeof(qmsg));
    if (r >= 0) {
        r = rndis_get_resp(h, (uint8_t)ctrl_if, resp, sizeof(resp), RNDIS_MSG_QUERY_CMPLT);
        if (r >= 24) {
            uint32_t st = get_le32(resp + 12);
            uint32_t blen = get_le32(resp + 16);
            uint32_t boff = get_le32(resp + 20);
            if (st == 0 && blen >= 6 && (uint32_t)r >= 8 + boff + 6) {
                const uint8_t *m = resp + 8 + boff;
                printf("  [OK] OID_802_3_PERMANENT_ADDRESS (host_mac) = %02x:%02x:%02x:%02x:%02x:%02x\n",
                       m[0], m[1], m[2], m[3], m[4], m[5]);
            } else {
                printf("  [WARN] OID query status=0x%08x blen=%u boff=%u r=%d\n", st, blen, boff, r);
            }
        } else {
            printf("  [ERR] GET QUERY_CMPLT failed: %d (%s)\n", r, r < 0 ? libusb_error_name(r) : "short");
        }
    }

halt:
    {
        uint8_t hmsg[12];
        put_le32(hmsg + 0, RNDIS_MSG_HALT);
        put_le32(hmsg + 4, 12);
        put_le32(hmsg + 8, 3);
        (void)rndis_send_cmd(h, (uint8_t)ctrl_if, hmsg, sizeof(hmsg));
    }
out:
    if (claimed_data) libusb_release_interface(h, data_if);
    if (claimed_ctrl) libusb_release_interface(h, ctrl_if);
    libusb_close(h);
}

int main(void) {
    libusb_context *ctx = NULL;
    if (libusb_init(&ctx) != 0) {
        fprintf(stderr, "libusb_init failed\n");
        return 1;
    }
    libusb_device **list = NULL;
    ssize_t cnt = libusb_get_device_list(ctx, &list);
    printf("Found %zd USB device(s)\n", cnt);
    for (ssize_t i = 0; i < cnt; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(list[i], &desc) != 0) continue;
        printf("\nDevice %zd: VID=0x%04x PID=0x%04x class=0x%02x sub=0x%02x proto=0x%02x%s\n",
               i, desc.idVendor, desc.idProduct,
               desc.bDeviceClass, desc.bDeviceSubClass, desc.bDeviceProtocol,
               desc.idVendor == 0x22d9 ? "  <-- OPPO" : "");
        probe_rndis_device(list[i], &desc);
    }
    if (list) libusb_free_device_list(list, 1);
    libusb_exit(ctx);
    return 0;
}
