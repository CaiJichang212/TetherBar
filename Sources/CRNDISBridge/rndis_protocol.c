#include "rndis_internal.h"

#include <string.h>

size_t rndis_build_initialize(
    uint32_t request_id,
    uint32_t host_max_transfer_size,
    uint8_t *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap < 24) {
        return 0;
    }
    memset(out_buf, 0, 24);
    rndis_put_le32(out_buf + 0, RNDIS_MSG_INITIALIZE);
    rndis_put_le32(out_buf + 4, 24u);
    rndis_put_le32(out_buf + 8, request_id);
    rndis_put_le32(out_buf + 12, 1u); /* MajorVersion */
    rndis_put_le32(out_buf + 16, 0u); /* MinorVersion */
    rndis_put_le32(out_buf + 20, host_max_transfer_size);
    return 24;
}

size_t rndis_build_query(
    uint32_t request_id,
    uint32_t oid,
    uint8_t *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap < 28) {
        return 0;
    }
    memset(out_buf, 0, 28);
    rndis_put_le32(out_buf + 0, RNDIS_MSG_QUERY);
    rndis_put_le32(out_buf + 4, 28u);
    rndis_put_le32(out_buf + 8, request_id);
    rndis_put_le32(out_buf + 12, oid);
    rndis_put_le32(out_buf + 16, 0u);  /* InformationBufferLength */
    rndis_put_le32(out_buf + 20, 20u); /* InformationBufferOffset */
    rndis_put_le32(out_buf + 24, 0u);  /* DeviceVcHandle */
    return 28;
}

size_t rndis_build_set(
    uint32_t request_id,
    uint32_t oid,
    const uint8_t *value,
    size_t value_len,
    uint8_t *out_buf,
    size_t out_cap
) {
    if (!out_buf || (value_len > 0 && !value)) {
        return 0;
    }
    if (value_len > UINT32_MAX - 28u) {
        return 0;
    }
    size_t msg_len = 28u + value_len;
    if (out_cap < msg_len) {
        return 0;
    }
    memset(out_buf, 0, 28);
    rndis_put_le32(out_buf + 0, RNDIS_MSG_SET);
    rndis_put_le32(out_buf + 4, (uint32_t)msg_len);
    rndis_put_le32(out_buf + 8, request_id);
    rndis_put_le32(out_buf + 12, oid);
    rndis_put_le32(out_buf + 16, (uint32_t)value_len);
    rndis_put_le32(out_buf + 20, 20u); /* InformationBufferOffset from RequestId */
    rndis_put_le32(out_buf + 24, 0u);  /* DeviceVcHandle */
    if (value_len > 0) {
        memcpy(out_buf + 28, value, value_len);
    }
    return msg_len;
}

size_t rndis_build_keepalive(
    uint32_t request_id,
    uint8_t *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap < 12) {
        return 0;
    }
    rndis_put_le32(out_buf + 0, RNDIS_MSG_KEEPALIVE);
    rndis_put_le32(out_buf + 4, 12u);
    rndis_put_le32(out_buf + 8, request_id);
    return 12;
}

size_t rndis_build_halt(
    uint32_t request_id,
    uint8_t *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap < 12) {
        return 0;
    }
    rndis_put_le32(out_buf + 0, RNDIS_MSG_HALT);
    rndis_put_le32(out_buf + 4, 12u);
    rndis_put_le32(out_buf + 8, request_id);
    return 12;
}

int rndis_is_indicate_status_msg(const uint8_t *buf, size_t len) {
    if (!buf || len < 4) {
        return 0;
    }
    return rndis_get_le32(buf) == RNDIS_MSG_INDICATE_STATUS;
}

int rndis_parse_initialize_cmplt(
    const uint8_t *buf,
    size_t len,
    rndis_init_reply_t *out_reply
) {
    if (!buf || !out_reply || len < 52) {
        return RNDIS_ERR_HANDSHAKE;
    }
    if (rndis_get_le32(buf + 0) != RNDIS_MSG_INITIALIZE_CMPLT) {
        return RNDIS_ERR_HANDSHAKE;
    }
    uint32_t msg_len = rndis_get_le32(buf + 4);
    if (msg_len < 52 || msg_len > len) {
        return RNDIS_ERR_HANDSHAKE;
    }

    out_reply->request_id = rndis_get_le32(buf + 8);
    out_reply->status = rndis_get_le32(buf + 12);
    out_reply->major_version = rndis_get_le32(buf + 16);
    out_reply->minor_version = rndis_get_le32(buf + 20);
    out_reply->device_flags = rndis_get_le32(buf + 24);
    out_reply->medium = rndis_get_le32(buf + 28);
    out_reply->max_packets_per_transfer = rndis_get_le32(buf + 32);
    out_reply->max_transfer_size = rndis_get_le32(buf + 36);
    out_reply->packet_alignment_factor = rndis_get_le32(buf + 40);
    return RNDIS_OK;
}

int rndis_parse_query_mac_cmplt(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_status,
    uint8_t out_mac[6]
) {
    if (!buf || !out_mac || len < 24) {
        return RNDIS_ERR_HANDSHAKE;
    }
    if (rndis_get_le32(buf + 0) != RNDIS_MSG_QUERY_CMPLT) {
        return RNDIS_ERR_HANDSHAKE;
    }
    uint32_t msg_len = rndis_get_le32(buf + 4);
    if (msg_len < 24 || msg_len > len) {
        return RNDIS_ERR_HANDSHAKE;
    }
    uint32_t status = rndis_get_le32(buf + 12);
    uint32_t info_len = rndis_get_le32(buf + 16);
    uint32_t info_off = rndis_get_le32(buf + 20);

    if (out_status) {
        *out_status = status;
    }
    if (status != RNDIS_STATUS_SUCCESS) {
        return RNDIS_ERR_HANDSHAKE;
    }
    if (info_len < 6 || info_off > msg_len - 8 || 6 > msg_len - 8 - info_off) {
        return RNDIS_ERR_HANDSHAKE;
    }
    memcpy(out_mac, buf + 8 + info_off, 6);
    return RNDIS_OK;
}

int rndis_parse_status_cmplt(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_request_id,
    uint32_t *out_status
) {
    if (!buf || len < 16) {
        return RNDIS_ERR_HANDSHAKE;
    }
    uint32_t msg_len = rndis_get_le32(buf + 4);
    if (msg_len < 16 || msg_len > len) {
        return RNDIS_ERR_HANDSHAKE;
    }
    if (out_request_id) {
        *out_request_id = rndis_get_le32(buf + 8);
    }
    if (out_status) {
        *out_status = rndis_get_le32(buf + 12);
    }
    return RNDIS_OK;
}

int rndis_validate_host_mac(const uint8_t mac[6]) {
    if (!mac) {
        return 0;
    }
    int all_zero = 1;
    for (int i = 0; i < 6; i++) {
        if (mac[i] != 0) {
            all_zero = 0;
            break;
        }
    }
    if (all_zero) {
        return 0;
    }
    /* Must be unicast (LSB of first octet == 0) */
    if ((mac[0] & 0x01u) != 0) {
        return 0;
    }
    return 1;
}

void rndis_generate_fallback_mac(
    uint16_t vid,
    uint16_t pid,
    uint32_t location_id,
    uint8_t out_mac[6]
) {
    if (!out_mac) {
        return;
    }
    /* Deterministic locally-administered unicast MAC (02:...) */
    uint32_t hash = 2166136261u;
    hash = (hash ^ (uint32_t)vid) * 16777619u;
    hash = (hash ^ (uint32_t)pid) * 16777619u;
    hash = (hash ^ location_id) * 16777619u;

    out_mac[0] = 0x02u;
    out_mac[1] = (uint8_t)((vid >> 8) & 0xFFu);
    out_mac[2] = (uint8_t)(vid & 0xFFu);
    out_mac[3] = (uint8_t)((hash >> 16) & 0xFFu);
    out_mac[4] = (uint8_t)((hash >> 8) & 0xFFu);
    out_mac[5] = (uint8_t)(hash & 0xFFu);
    /* Guarantee non-zero tail even for degenerate inputs */
    if (out_mac[1] == 0 && out_mac[2] == 0 && out_mac[3] == 0 &&
        out_mac[4] == 0 && out_mac[5] == 0) {
        out_mac[5] = 0x01u;
    }
}

size_t rndis_unpack_packets(
    const uint8_t *buf,
    size_t len,
    rndis_frame_cb on_frame,
    void *ctx,
    uint64_t *out_drops
) {
    size_t unpacked = 0;
    uint64_t drops = 0;

    if (!buf || len < RNDIS_PACKET_HEADER_LEN) {
        if (out_drops) {
            *out_drops = 0;
        }
        return 0;
    }

    size_t offset = 0;
    while (offset + RNDIS_PACKET_HEADER_LEN <= len) {
        const uint8_t *msg = buf + offset;
        uint32_t msg_type = rndis_get_le32(msg + 0);
        uint32_t msg_len = rndis_get_le32(msg + 4);

        /* Zero-tail termination */
        if (msg_type == 0 && msg_len == 0) {
            break;
        }

        if (msg_type != RNDIS_MSG_PACKET) {
            drops++;
            break;
        }

        if (msg_len < RNDIS_PACKET_HEADER_LEN || msg_len > (len - offset)) {
            drops++;
            break;
        }

        uint32_t data_offset = rndis_get_le32(msg + 8);
        uint32_t data_len = rndis_get_le32(msg + 12);

        if (data_offset < RNDIS_PACKET_DATA_OFFSET ||
            data_offset > msg_len - 8u ||
            data_len > msg_len - 8u - data_offset) {
            drops++;
            break;
        }

        if (data_len < RNDIS_MIN_ETH_FRAME_LEN || data_len > RNDIS_MAX_ETH_FRAME_LEN) {
            drops++;
        } else {
            const uint8_t *eth_frame = msg + 8 + data_offset;
            if (on_frame) {
                on_frame(eth_frame, (size_t)data_len, ctx);
            }
            unpacked++;
        }

        offset += (size_t)msg_len;
    }

    if (out_drops) {
        *out_drops = drops;
    }
    return unpacked;
}

int rndis_pack_packet(
    const uint8_t *eth_frame,
    size_t eth_len,
    uint32_t dev_max_transfer_size,
    uint8_t *out_buf,
    size_t out_cap,
    size_t *out_len
) {
    if (!eth_frame || !out_buf || !out_len) {
        return RNDIS_ERR_INVALID_ARG;
    }
    if (eth_len < RNDIS_MIN_ETH_FRAME_LEN || eth_len > RNDIS_MAX_ETH_FRAME_LEN) {
        return RNDIS_ERR_INVALID_ARG;
    }

    size_t msg_len = RNDIS_PACKET_HEADER_LEN + eth_len;
    if (dev_max_transfer_size > 0 && msg_len > (size_t)dev_max_transfer_size) {
        return RNDIS_ERR_INVALID_ARG;
    }
    if (msg_len > out_cap) {
        return RNDIS_ERR_INVALID_ARG;
    }

    memset(out_buf, 0, RNDIS_PACKET_HEADER_LEN);
    rndis_put_le32(out_buf + 0, RNDIS_MSG_PACKET);
    rndis_put_le32(out_buf + 4, (uint32_t)msg_len);
    rndis_put_le32(out_buf + 8, RNDIS_PACKET_DATA_OFFSET);
    rndis_put_le32(out_buf + 12, (uint32_t)eth_len);

    memcpy(out_buf + RNDIS_PACKET_HEADER_LEN, eth_frame, eth_len);
    *out_len = msg_len;
    return RNDIS_OK;
}
