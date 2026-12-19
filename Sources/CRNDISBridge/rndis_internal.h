#ifndef RNDIS_INTERNAL_H
#define RNDIS_INTERNAL_H

#include "rndis_bridge.h"

#include <libusb.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>

/* ---- Constants ---- */

#define RNDIS_HOST_MAX_TRANSFER_SIZE  32768u
#define RNDIS_TRANSFER_POOL_SIZE      24
#define RNDIS_MIN_ETH_FRAME_LEN       14u
#define RNDIS_MAX_ETH_FRAME_LEN       1518u
#define RNDIS_PACKET_HEADER_LEN       44u
#define RNDIS_PACKET_DATA_OFFSET      36u

#define RNDIS_MSG_PACKET              0x00000001u
#define RNDIS_MSG_INITIALIZE          0x00000002u
#define RNDIS_MSG_INITIALIZE_CMPLT    0x80000002u
#define RNDIS_MSG_HALT                0x00000003u
#define RNDIS_MSG_QUERY               0x00000004u
#define RNDIS_MSG_QUERY_CMPLT         0x80000004u
#define RNDIS_MSG_SET                 0x00000005u
#define RNDIS_MSG_SET_CMPLT           0x80000005u
#define RNDIS_MSG_RESET               0x00000006u
#define RNDIS_MSG_RESET_CMPLT         0x80000006u
#define RNDIS_MSG_INDICATE_STATUS     0x00000007u
#define RNDIS_MSG_KEEPALIVE           0x00000008u
#define RNDIS_MSG_KEEPALIVE_CMPLT     0x80000008u

#define RNDIS_OID_GEN_CURRENT_PACKET_FILTER 0x0001010Eu
#define RNDIS_OID_802_3_PERMANENT_ADDRESS   0x01010101u

#define RNDIS_PACKET_TYPE_DIRECTED      0x00000001u
#define RNDIS_PACKET_TYPE_MULTICAST     0x00000002u
#define RNDIS_PACKET_TYPE_ALL_MULTICAST 0x00000004u
#define RNDIS_PACKET_TYPE_BROADCAST     0x00000008u
#define RNDIS_PACKET_TYPE_PROMISCUOUS   0x00000020u

#define RNDIS_STATUS_SUCCESS            0x00000000u

#define CDC_SEND_ENCAPSULATED_COMMAND   0x00
#define CDC_GET_ENCAPSULATED_RESPONSE   0x01
#define CDC_REQ_TYPE_OUT                0x21
#define CDC_REQ_TYPE_IN                 0xA1

#define RNDIS_CTRL_BUF_SIZE             1024u
#define RNDIS_INTR_BUF_SIZE             64u
#define RNDIS_KEEPALIVE_INTERVAL_SEC    10
#define RNDIS_BPF_TARGET_BLEN           524288u
#define RNDIS_FETH_UNIT_START           10
#define RNDIS_FETH_UNIT_END             98
#define RNDIS_FETH_MTU                  1500

/* ---- Inline LE helpers ---- */

static inline uint32_t rndis_get_le32(const uint8_t *p) {
    return (uint32_t)p[0]
        | ((uint32_t)p[1] << 8)
        | ((uint32_t)p[2] << 16)
        | ((uint32_t)p[3] << 24);
}

static inline void rndis_put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

/* ---- rndis_protocol.c ---- */

typedef struct rndis_init_reply {
    uint32_t request_id;
    uint32_t status;
    uint32_t major_version;
    uint32_t minor_version;
    uint32_t device_flags;
    uint32_t medium;
    uint32_t max_packets_per_transfer;
    uint32_t max_transfer_size;
    uint32_t packet_alignment_factor;
} rndis_init_reply_t;

size_t rndis_build_initialize(
    uint32_t request_id,
    uint32_t host_max_transfer_size,
    uint8_t *out_buf,
    size_t out_cap
);

size_t rndis_build_query(
    uint32_t request_id,
    uint32_t oid,
    uint8_t *out_buf,
    size_t out_cap
);

size_t rndis_build_set(
    uint32_t request_id,
    uint32_t oid,
    const uint8_t *value,
    size_t value_len,
    uint8_t *out_buf,
    size_t out_cap
);

size_t rndis_build_keepalive(
    uint32_t request_id,
    uint8_t *out_buf,
    size_t out_cap
);

size_t rndis_build_halt(
    uint32_t request_id,
    uint8_t *out_buf,
    size_t out_cap
);

int rndis_parse_initialize_cmplt(
    const uint8_t *buf,
    size_t len,
    rndis_init_reply_t *out_reply
);

int rndis_parse_query_mac_cmplt(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_status,
    uint8_t out_mac[6]
);

int rndis_parse_status_cmplt(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_request_id,
    uint32_t *out_status
);

int rndis_is_indicate_status_msg(const uint8_t *buf, size_t len);

void rndis_generate_fallback_mac(
    uint16_t vid,
    uint16_t pid,
    uint32_t location_id,
    uint8_t out_mac[6]
);

/* ---- usb_async.c ---- */

int rndis_usb_is_rndis_ctrl_class(uint8_t cls, uint8_t sub, uint8_t proto);
int rndis_usb_is_cdc_ncm_or_ecm(uint8_t cls, uint8_t sub, uint8_t proto);
int rndis_usb_is_adb(uint8_t cls, uint8_t sub, uint8_t proto);

int rndis_usb_open_and_claim(
    libusb_context *ctx,
    const rndis_usb_candidate_t *target,
    libusb_device_handle **out_handle,
    rndis_usb_candidate_t *out_resolved
);

void rndis_usb_release_and_close(
    libusb_device_handle *handle,
    int ctrl_if,
    int data_if,
    int claimed_ctrl,
    int claimed_data
);

/* ---- feth_bpf.c ---- */

int rndis_sysctls_save_and_enforce(rndis_fake_sysctls_t *out_orig);

int rndis_feth_create_pair(
    const uint8_t host_mac[6],
    char out_host_if[16],
    char out_bpf_if[16]
);

int rndis_bpf_open_and_configure(
    const char *bpf_if,
    int *out_fd,
    uint32_t *out_blen
);

/* ---- bridge_engine.c ---- */

typedef struct rndis_tx_slot {
    struct rndis_bridge *bridge;
    struct libusb_transfer *transfer;
    uint8_t *buf;
    size_t cap;
    _Atomic int in_use;
} rndis_tx_slot_t;

typedef struct rndis_rx_slot {
    struct rndis_bridge *bridge;
    struct libusb_transfer *transfer;
    uint8_t *buf;
    size_t cap;
    int in_flight;
} rndis_rx_slot_t;

struct rndis_bridge {
    libusb_context *usb_ctx;
    libusb_device_handle *usb_handle;
    rndis_usb_candidate_t dev;
    int claimed_ctrl;
    int claimed_data;

    char host_if[16];
    char bpf_if[16];
    uint8_t host_mac[6];
    rndis_fake_sysctls_t orig_sysctls;
    int feth_created;

    int bpf_fd;
    uint32_t bpf_blen;
    uint8_t *bpf_read_buf;
    int stop_pipe[2];

    uint32_t dev_max_transfer_size;
    uint32_t max_packets_per_transfer;
    size_t tx_slot_cap;

    rndis_rx_slot_t rx_pool[RNDIS_TRANSFER_POOL_SIZE];
    rndis_tx_slot_t tx_pool[RNDIS_TRANSFER_POOL_SIZE];

    struct libusb_transfer *intr_transfer;
    uint8_t intr_buf[RNDIS_INTR_BUF_SIZE];
    int intr_in_flight;

    struct libusb_transfer *ctrl_transfer;
    uint8_t ctrl_buf[8 + RNDIS_CTRL_BUF_SIZE];
    int ctrl_in_flight;

    /* Serial control state machine (Thread 1 only) */
    uint32_t next_request_id;
    int ctrl_state;
    int ctrl_waiting_resp;
    int ctrl_need_get_resp;
    uint32_t packet_filter_attempt;
    int handshake_done;
    int handshake_rc;
    int halt_sent;
    int halt_done;
    int64_t next_keepalive_ms;
    int64_t ctrl_deadline_ms;

    /* Synchronization & shutdown */
    pthread_mutex_t mu;
    pthread_cond_t cv_handshake;
    pthread_cond_t cv_tx_slot;

    _Atomic int stopping;
    _Atomic int device_unplugged;
    _Atomic int fatal_reported;
    _Atomic int in_flight_count;
    _Atomic int thread1_started;
    _Atomic int thread2_started;

    pthread_t thread1;
    pthread_t thread2;

    rndis_fatal_error_cb fatal_cb;
    void *fatal_ctx;

    _Atomic uint64_t rx_bytes;
    _Atomic uint64_t tx_bytes;
    _Atomic uint64_t rx_packets;
    _Atomic uint64_t tx_packets;
    _Atomic uint64_t drops;
};

#endif /* RNDIS_INTERNAL_H */
