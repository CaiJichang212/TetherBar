#include "rndis_internal.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/select.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static int bridge_debug_enabled(void) {
    const char *env = getenv("RNDIS_BRIDGE_DEBUG");
    return (env && env[0] != '\0' && strcmp(env, "0") != 0) ? 1 : 0;
}

static _Atomic uint32_t g_dbg_bpf_reads = 0;
static _Atomic uint32_t g_dbg_tx_done = 0;
static _Atomic uint32_t g_dbg_rx_done = 0;

enum rndis_ctrl_state {
    CTRL_STATE_INIT_SEND = 0,
    CTRL_STATE_INIT_WAIT,
    CTRL_STATE_QUERY_MAC_SEND,
    CTRL_STATE_QUERY_MAC_WAIT,
    CTRL_STATE_SET_FILTER_SEND,
    CTRL_STATE_SET_FILTER_WAIT,
    CTRL_STATE_RUNNING,
    CTRL_STATE_KEEPALIVE_WAIT,
    CTRL_STATE_HALT_SEND,
    CTRL_STATE_HALT_WAIT,
    CTRL_STATE_DONE
};

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

static void report_fatal(rndis_bridge_t *b, int err_code, const char *reason) {
    int expected = 0;
    if (atomic_compare_exchange_strong(&b->fatal_reported, &expected, 1)) {
        if (b->fatal_cb) {
            b->fatal_cb(err_code, reason ? reason : "fatal bridge error", b->fatal_ctx);
        }
    }
}

static void finish_handshake(rndis_bridge_t *b, int rc) {
    pthread_mutex_lock(&b->mu);
    if (!b->handshake_done) {
        b->handshake_done = 1;
        b->handshake_rc = rc;
        pthread_cond_broadcast(&b->cv_handshake);
    }
    pthread_mutex_unlock(&b->mu);
}

/* ---- Control state machine helpers (Thread 1 only) ---- */

static void ctrl_submit_send(rndis_bridge_t *b, const uint8_t *msg, size_t len, unsigned int timeout_ms);
static void ctrl_submit_get_resp(rndis_bridge_t *b, unsigned int timeout_ms);

static void ctrl_start_next_step(rndis_bridge_t *b) {
    if (atomic_load(&b->device_unplugged)) {
        b->ctrl_state = CTRL_STATE_DONE;
        b->halt_done = 1;
        finish_handshake(b, RNDIS_ERR_NO_DEVICE);
        return;
    }

    if (atomic_load(&b->stopping)) {
        if (!b->halt_sent && b->ctrl_state >= CTRL_STATE_RUNNING) {
            b->halt_sent = 1;
            b->ctrl_state = CTRL_STATE_HALT_SEND;
            uint8_t hmsg[12];
            size_t hlen = rndis_build_halt(++b->next_request_id, hmsg, sizeof(hmsg));
            ctrl_submit_send(b, hmsg, hlen, 200);
        } else {
            b->halt_done = 1;
            b->ctrl_state = CTRL_STATE_DONE;
            finish_handshake(b, RNDIS_ERR_HANDSHAKE);
        }
        return;
    }

    switch (b->ctrl_state) {
    case CTRL_STATE_INIT_SEND: {
        uint8_t imsg[24];
        size_t ilen = rndis_build_initialize(++b->next_request_id, RNDIS_HOST_MAX_TRANSFER_SIZE, imsg, sizeof(imsg));
        b->ctrl_state = CTRL_STATE_INIT_WAIT;
        b->ctrl_deadline_ms = now_ms() + 3000;
        ctrl_submit_send(b, imsg, ilen, 2000);
        break;
    }
    case CTRL_STATE_QUERY_MAC_SEND: {
        uint8_t qmsg[28];
        size_t qlen = rndis_build_query(++b->next_request_id, RNDIS_OID_802_3_PERMANENT_ADDRESS, qmsg, sizeof(qmsg));
        b->ctrl_state = CTRL_STATE_QUERY_MAC_WAIT;
        b->ctrl_deadline_ms = now_ms() + 2000;
        ctrl_submit_send(b, qmsg, qlen, 2000);
        break;
    }
    case CTRL_STATE_SET_FILTER_SEND: {
        uint32_t filter = (b->packet_filter_attempt == 0)
            ? (RNDIS_PACKET_TYPE_DIRECTED | RNDIS_PACKET_TYPE_BROADCAST |
               RNDIS_PACKET_TYPE_ALL_MULTICAST | RNDIS_PACKET_TYPE_PROMISCUOUS)
            : (RNDIS_PACKET_TYPE_DIRECTED | RNDIS_PACKET_TYPE_BROADCAST |
               RNDIS_PACKET_TYPE_ALL_MULTICAST);
        uint8_t val[4];
        rndis_put_le32(val, filter);
        uint8_t smsg[32];
        size_t slen = rndis_build_set(++b->next_request_id, RNDIS_OID_GEN_CURRENT_PACKET_FILTER, val, sizeof(val), smsg, sizeof(smsg));
        b->ctrl_state = CTRL_STATE_SET_FILTER_WAIT;
        b->ctrl_deadline_ms = now_ms() + 2000;
        ctrl_submit_send(b, smsg, slen, 2000);
        break;
    }
    case CTRL_STATE_RUNNING: {
        int64_t t = now_ms();
        if (t >= b->next_keepalive_ms) {
            uint8_t kmsg[12];
            size_t klen = rndis_build_keepalive(++b->next_request_id, kmsg, sizeof(kmsg));
            b->ctrl_state = CTRL_STATE_KEEPALIVE_WAIT;
            b->ctrl_deadline_ms = t + 2000;
            b->next_keepalive_ms = t + (int64_t)RNDIS_KEEPALIVE_INTERVAL_SEC * 1000LL;
            ctrl_submit_send(b, kmsg, klen, 1500);
        }
        break;
    }
    default:
        break;
    }
}

static void handle_ctrl_response(rndis_bridge_t *b, const uint8_t *resp, size_t len) {
    /* Filter out unsolicited INDICATE_STATUS_MSG (no RequestId) */
    if (rndis_is_indicate_status_msg(resp, len)) {
        if (!atomic_load(&b->stopping) && b->ctrl_waiting_resp) {
            ctrl_submit_get_resp(b, 1500);
        }
        return;
    }

    if (len < 8) {
        return;
    }
    uint32_t mtype = rndis_get_le32(resp);

    switch (b->ctrl_state) {
    case CTRL_STATE_INIT_WAIT: {
        if (mtype != RNDIS_MSG_INITIALIZE_CMPLT) {
            ctrl_submit_get_resp(b, 1500);
            return;
        }
        rndis_init_reply_t reply;
        if (rndis_parse_initialize_cmplt(resp, len, &reply) != RNDIS_OK ||
            reply.status != RNDIS_STATUS_SUCCESS) {
            b->ctrl_waiting_resp = 0;
            b->ctrl_state = CTRL_STATE_DONE;
            finish_handshake(b, RNDIS_ERR_HANDSHAKE);
            return;
        }
        b->dev_max_transfer_size = reply.max_transfer_size > 0
            ? reply.max_transfer_size
            : (RNDIS_PACKET_HEADER_LEN + RNDIS_MAX_ETH_FRAME_LEN);
        b->max_packets_per_transfer = reply.max_packets_per_transfer > 0
            ? reply.max_packets_per_transfer
            : 1u;
        b->ctrl_waiting_resp = 0;
        b->ctrl_state = CTRL_STATE_QUERY_MAC_SEND;
        ctrl_start_next_step(b);
        break;
    }
    case CTRL_STATE_QUERY_MAC_WAIT: {
        if (mtype != RNDIS_MSG_QUERY_CMPLT) {
            ctrl_submit_get_resp(b, 1500);
            return;
        }
        uint32_t st = 0;
        uint8_t mac[6];
        memset(mac, 0, sizeof(mac));
        if (rndis_parse_query_mac_cmplt(resp, len, &st, mac) == RNDIS_OK &&
            rndis_validate_host_mac(mac)) {
            memcpy(b->host_mac, mac, 6);
        } else {
            rndis_generate_fallback_mac(b->dev.vid, b->dev.pid, b->dev.location_id, b->host_mac);
        }
        b->ctrl_waiting_resp = 0;
        b->packet_filter_attempt = 0;
        b->ctrl_state = CTRL_STATE_SET_FILTER_SEND;
        ctrl_start_next_step(b);
        break;
    }
    case CTRL_STATE_SET_FILTER_WAIT: {
        if (mtype != RNDIS_MSG_SET_CMPLT) {
            ctrl_submit_get_resp(b, 1500);
            return;
        }
        uint32_t req_id = 0, st = 0;
        if ((rndis_parse_status_cmplt(resp, len, &req_id, &st) != RNDIS_OK || st != RNDIS_STATUS_SUCCESS) &&
            b->packet_filter_attempt == 0) {
            b->packet_filter_attempt = 1;
            b->ctrl_waiting_resp = 0;
            b->ctrl_state = CTRL_STATE_SET_FILTER_SEND;
            ctrl_start_next_step(b);
            return;
        }
        b->ctrl_waiting_resp = 0;
        b->ctrl_state = CTRL_STATE_RUNNING;
        b->next_keepalive_ms = now_ms() + (int64_t)RNDIS_KEEPALIVE_INTERVAL_SEC * 1000LL;
        finish_handshake(b, RNDIS_OK);
        break;
    }
    case CTRL_STATE_KEEPALIVE_WAIT: {
        if (mtype != RNDIS_MSG_KEEPALIVE_CMPLT) {
            ctrl_submit_get_resp(b, 1500);
            return;
        }
        b->ctrl_waiting_resp = 0;
        b->ctrl_state = CTRL_STATE_RUNNING;
        break;
    }
    default:
        b->ctrl_waiting_resp = 0;
        break;
    }
}

static void LIBUSB_CALL on_ctrl_complete(struct libusb_transfer *t) {
    rndis_bridge_t *b = (rndis_bridge_t *)t->user_data;
    b->ctrl_in_flight = 0;
    atomic_fetch_sub(&b->in_flight_count, 1);

    if (t->status == LIBUSB_TRANSFER_NO_DEVICE) {
        atomic_store(&b->device_unplugged, 1);
        b->halt_done = 1;
        b->ctrl_waiting_resp = 0;
        finish_handshake(b, RNDIS_ERR_NO_DEVICE);
        if (!atomic_load(&b->stopping)) {
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected");
        }
        return;
    }

    if (t->status == LIBUSB_TRANSFER_CANCELLED) {
        b->halt_done = 1;
        b->ctrl_waiting_resp = 0;
        finish_handshake(b, RNDIS_ERR_HANDSHAKE);
        return;
    }

    uint8_t bm_req = b->ctrl_buf[0];
    int is_in = (bm_req & 0x80u) != 0;

    if (!is_in) {
        /* SEND_ENCAPSULATED_COMMAND completed */
        if (b->ctrl_state == CTRL_STATE_HALT_SEND) {
            b->halt_done = 1;
            b->ctrl_state = CTRL_STATE_DONE;
            return;
        }
        if (t->status != LIBUSB_TRANSFER_COMPLETED) {
            if (b->ctrl_state < CTRL_STATE_RUNNING) {
                finish_handshake(b, RNDIS_ERR_HANDSHAKE);
            } else {
                b->ctrl_state = CTRL_STATE_RUNNING;
            }
            return;
        }
        b->ctrl_waiting_resp = 1;
        ctrl_submit_get_resp(b, 2000);
    } else {
        /* GET_ENCAPSULATED_RESPONSE completed */
        if (t->status != LIBUSB_TRANSFER_COMPLETED) {
            if (b->ctrl_state < CTRL_STATE_RUNNING) {
                if (now_ms() < b->ctrl_deadline_ms && !atomic_load(&b->stopping)) {
                    ctrl_submit_get_resp(b, 1000);
                } else {
                    b->ctrl_waiting_resp = 0;
                    finish_handshake(b, RNDIS_ERR_HANDSHAKE);
                }
            } else {
                b->ctrl_waiting_resp = 0;
                b->ctrl_state = CTRL_STATE_RUNNING;
            }
            return;
        }
        const uint8_t *payload = b->ctrl_buf + LIBUSB_CONTROL_SETUP_SIZE;
        size_t payload_len = (t->actual_length > 0) ? (size_t)t->actual_length : 0;
        handle_ctrl_response(b, payload, payload_len);
    }
}

static void ctrl_submit_send(rndis_bridge_t *b, const uint8_t *msg, size_t len, unsigned int timeout_ms) {
    if (!b->ctrl_transfer || b->ctrl_in_flight || len > RNDIS_CTRL_BUF_SIZE) {
        return;
    }
    libusb_fill_control_setup(
        b->ctrl_buf,
        CDC_REQ_TYPE_OUT,
        CDC_SEND_ENCAPSULATED_COMMAND,
        0,
        (uint16_t)b->dev.ctrl_interface,
        (uint16_t)len
    );
    if (len > 0) {
        memcpy(b->ctrl_buf + LIBUSB_CONTROL_SETUP_SIZE, msg, len);
    }
    libusb_fill_control_transfer(b->ctrl_transfer, b->usb_handle, b->ctrl_buf, on_ctrl_complete, b, timeout_ms);

    b->ctrl_in_flight = 1;
    atomic_fetch_add(&b->in_flight_count, 1);
    int r = libusb_submit_transfer(b->ctrl_transfer);
    if (r != 0) {
        b->ctrl_in_flight = 0;
        atomic_fetch_sub(&b->in_flight_count, 1);
        if (r == LIBUSB_ERROR_NO_DEVICE) {
            atomic_store(&b->device_unplugged, 1);
        }
        if (b->ctrl_state == CTRL_STATE_HALT_SEND) {
            b->halt_done = 1;
        } else if (b->ctrl_state < CTRL_STATE_RUNNING) {
            finish_handshake(b, RNDIS_ERR_HANDSHAKE);
        }
    }
}

static void ctrl_submit_get_resp(rndis_bridge_t *b, unsigned int timeout_ms) {
    if (!b->ctrl_transfer || b->ctrl_in_flight) {
        if (!b->ctrl_in_flight) {
            b->ctrl_need_get_resp = 0;
        } else {
            b->ctrl_need_get_resp = 1;
        }
        return;
    }
    b->ctrl_need_get_resp = 0;
    libusb_fill_control_setup(
        b->ctrl_buf,
        CDC_REQ_TYPE_IN,
        CDC_GET_ENCAPSULATED_RESPONSE,
        0,
        (uint16_t)b->dev.ctrl_interface,
        (uint16_t)RNDIS_CTRL_BUF_SIZE
    );
    libusb_fill_control_transfer(b->ctrl_transfer, b->usb_handle, b->ctrl_buf, on_ctrl_complete, b, timeout_ms);

    b->ctrl_in_flight = 1;
    atomic_fetch_add(&b->in_flight_count, 1);
    int r = libusb_submit_transfer(b->ctrl_transfer);
    if (r != 0) {
        b->ctrl_in_flight = 0;
        atomic_fetch_sub(&b->in_flight_count, 1);
        if (r == LIBUSB_ERROR_NO_DEVICE) {
            atomic_store(&b->device_unplugged, 1);
        }
    }
}

/* ---- Interrupt IN listener ---- */

static void submit_intr_transfer(rndis_bridge_t *b);

static void LIBUSB_CALL on_intr_complete(struct libusb_transfer *t) {
    rndis_bridge_t *b = (rndis_bridge_t *)t->user_data;
    b->intr_in_flight = 0;
    atomic_fetch_sub(&b->in_flight_count, 1);

    if (t->status == LIBUSB_TRANSFER_NO_DEVICE) {
        atomic_store(&b->device_unplugged, 1);
        if (!atomic_load(&b->stopping)) {
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected");
        }
        return;
    }

    if (atomic_load(&b->stopping) || t->status == LIBUSB_TRANSFER_CANCELLED) {
        return;
    }

    if (t->status == LIBUSB_TRANSFER_COMPLETED && t->actual_length >= 1) {
        /* RESPONSE_AVAILABLE notification */
        if (b->ctrl_waiting_resp && !b->ctrl_in_flight) {
            ctrl_submit_get_resp(b, 1500);
        }
    }

    submit_intr_transfer(b);
}

static void submit_intr_transfer(rndis_bridge_t *b) {
    if (!b->intr_transfer || b->dev.ep_intr_in == 0 || b->intr_in_flight ||
        atomic_load(&b->stopping) || atomic_load(&b->device_unplugged)) {
        return;
    }
    libusb_fill_interrupt_transfer(
        b->intr_transfer,
        b->usb_handle,
        b->dev.ep_intr_in,
        b->intr_buf,
        (int)sizeof(b->intr_buf),
        on_intr_complete,
        b,
        0
    );
    b->intr_in_flight = 1;
    atomic_fetch_add(&b->in_flight_count, 1);
    int r = libusb_submit_transfer(b->intr_transfer);
    if (r != 0) {
        b->intr_in_flight = 0;
        atomic_fetch_sub(&b->in_flight_count, 1);
        if (r == LIBUSB_ERROR_NO_DEVICE) {
            atomic_store(&b->device_unplugged, 1);
        }
    }
}

/* ---- RX pipeline (Thread 1) ---- */

static void on_rx_frame(const uint8_t *frame, size_t frame_len, void *ctx) {
    rndis_bridge_t *b = (rndis_bridge_t *)ctx;
    if (b->bpf_fd < 0 || atomic_load(&b->stopping)) {
        return;
    }
    ssize_t w = write(b->bpf_fd, frame, frame_len);
    if (w == (ssize_t)frame_len) {
        atomic_fetch_add(&b->rx_bytes, (uint64_t)frame_len);
        atomic_fetch_add(&b->rx_packets, 1);
    } else {
        if (bridge_debug_enabled()) {
            fprintf(stderr, "[DEBUG] write(bpf_fd, %zu) failed: w=%zd errno=%d (%s)\n",
                    frame_len, w, errno, strerror(errno));
            fflush(stderr);
        }
        atomic_fetch_add(&b->drops, 1);
    }
}

static void LIBUSB_CALL on_rx_complete(struct libusb_transfer *t) {
    rndis_rx_slot_t *slot = (rndis_rx_slot_t *)t->user_data;
    rndis_bridge_t *b = slot->bridge;
    slot->in_flight = 0;
    atomic_fetch_sub(&b->in_flight_count, 1);

    if (t->status == LIBUSB_TRANSFER_NO_DEVICE) {
        atomic_store(&b->device_unplugged, 1);
        if (!atomic_load(&b->stopping)) {
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected during RX");
        }
        return;
    }

    if (atomic_load(&b->stopping) || t->status == LIBUSB_TRANSFER_CANCELLED) {
        return;
    }

    if (t->status == LIBUSB_TRANSFER_COMPLETED && t->actual_length > 0) {
        uint64_t drops = 0;
        size_t unpacked = rndis_unpack_packets(slot->buf, (size_t)t->actual_length, on_rx_frame, b, &drops);
        if (bridge_debug_enabled()) {
            uint32_t n = atomic_fetch_add(&g_dbg_rx_done, 1);
            if (n < 5) {
                fprintf(stderr, "[DEBUG] RX #%u: status=%d actual=%d unpacked=%zu drops=%llu\n",
                        n + 1, (int)t->status, t->actual_length, unpacked, (unsigned long long)drops);
                fflush(stderr);
            }
        }
        if (drops > 0) {
            atomic_fetch_add(&b->drops, drops);
        }
    } else if (t->status == LIBUSB_TRANSFER_OVERFLOW || t->status == LIBUSB_TRANSFER_ERROR) {
        if (bridge_debug_enabled()) {
            fprintf(stderr, "[DEBUG] RX error: status=%d actual=%d\n", (int)t->status, t->actual_length);
            fflush(stderr);
        }
        atomic_fetch_add(&b->drops, 1);
    }

    if (!atomic_load(&b->stopping) && !atomic_load(&b->device_unplugged)) {
        slot->in_flight = 1;
        atomic_fetch_add(&b->in_flight_count, 1);
        int r = libusb_submit_transfer(slot->transfer);
        if (r != 0) {
            slot->in_flight = 0;
            atomic_fetch_sub(&b->in_flight_count, 1);
            if (r == LIBUSB_ERROR_NO_DEVICE) {
                atomic_store(&b->device_unplugged, 1);
                report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected on RX resubmit");
            }
        }
    }
}

static int start_rx_pool(rndis_bridge_t *b) {
    for (int i = 0; i < RNDIS_TRANSFER_POOL_SIZE; i++) {
        rndis_rx_slot_t *slot = &b->rx_pool[i];
        slot->bridge = b;
        slot->cap = RNDIS_HOST_MAX_TRANSFER_SIZE;
        slot->buf = (uint8_t *)malloc(slot->cap);
        slot->transfer = libusb_alloc_transfer(0);
        if (!slot->buf || !slot->transfer) {
            return RNDIS_ERR_USB;
        }
        libusb_fill_bulk_transfer(
            slot->transfer,
            b->usb_handle,
            b->dev.ep_bulk_in,
            slot->buf,
            (int)slot->cap,
            on_rx_complete,
            slot,
            0
        );
        slot->in_flight = 1;
        atomic_fetch_add(&b->in_flight_count, 1);
        int r = libusb_submit_transfer(slot->transfer);
        if (r != 0) {
            slot->in_flight = 0;
            atomic_fetch_sub(&b->in_flight_count, 1);
            return RNDIS_ERR_USB;
        }
    }
    return RNDIS_OK;
}

/* ---- TX pool (submitted from Thread 2, recycled in Thread 1) ---- */

static void LIBUSB_CALL on_tx_complete(struct libusb_transfer *t) {
    rndis_tx_slot_t *slot = (rndis_tx_slot_t *)t->user_data;
    rndis_bridge_t *b = slot->bridge;

    if (t->status == LIBUSB_TRANSFER_NO_DEVICE) {
        atomic_store(&b->device_unplugged, 1);
        if (!atomic_load(&b->stopping)) {
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected during TX");
        }
    } else if (t->status == LIBUSB_TRANSFER_COMPLETED) {
        if (bridge_debug_enabled()) {
            uint32_t n = atomic_fetch_add(&g_dbg_tx_done, 1);
            if (n < 5) {
                fprintf(stderr, "[DEBUG] TX #%u: status=%d actual=%d\n",
                        n + 1, (int)t->status, t->actual_length);
                fflush(stderr);
            }
        }
        if (t->actual_length > (int)RNDIS_PACKET_HEADER_LEN) {
            atomic_fetch_add(&b->tx_bytes, (uint64_t)(t->actual_length - (int)RNDIS_PACKET_HEADER_LEN));
            atomic_fetch_add(&b->tx_packets, 1);
        }
    } else if (t->status != LIBUSB_TRANSFER_CANCELLED) {
        if (bridge_debug_enabled()) {
            fprintf(stderr, "[DEBUG] TX error: status=%d actual=%d\n",
                    (int)t->status, t->actual_length);
            fflush(stderr);
        }
        atomic_fetch_add(&b->drops, 1);
    }

    atomic_fetch_sub(&b->in_flight_count, 1);
    atomic_store(&slot->in_use, 0);

    pthread_mutex_lock(&b->mu);
    pthread_cond_signal(&b->cv_tx_slot);
    pthread_mutex_unlock(&b->mu);
}

static int alloc_tx_pool(rndis_bridge_t *b) {
    size_t max_allowed = RNDIS_PACKET_HEADER_LEN + RNDIS_MAX_ETH_FRAME_LEN;
    if (b->dev_max_transfer_size > 0 && (size_t)b->dev_max_transfer_size < max_allowed) {
        max_allowed = (size_t)b->dev_max_transfer_size;
    }
    if (max_allowed < RNDIS_PACKET_HEADER_LEN + RNDIS_MIN_ETH_FRAME_LEN) {
        max_allowed = RNDIS_PACKET_HEADER_LEN + RNDIS_MAX_ETH_FRAME_LEN;
    }
    b->tx_slot_cap = max_allowed;

    for (int i = 0; i < RNDIS_TRANSFER_POOL_SIZE; i++) {
        rndis_tx_slot_t *slot = &b->tx_pool[i];
        slot->bridge = b;
        slot->cap = b->tx_slot_cap;
        slot->buf = (uint8_t *)malloc(slot->cap);
        slot->transfer = libusb_alloc_transfer(0);
        atomic_init(&slot->in_use, 0);
        if (!slot->buf || !slot->transfer) {
            return RNDIS_ERR_USB;
        }
    }
    return RNDIS_OK;
}

static rndis_tx_slot_t *acquire_tx_slot(rndis_bridge_t *b) {
    for (;;) {
        if (atomic_load(&b->stopping) || atomic_load(&b->device_unplugged)) {
            return NULL;
        }
        for (int i = 0; i < RNDIS_TRANSFER_POOL_SIZE; i++) {
            int expected = 0;
            if (atomic_compare_exchange_strong(&b->tx_pool[i].in_use, &expected, 1)) {
                return &b->tx_pool[i];
            }
        }
        /* Bounded backpressure wait */
        pthread_mutex_lock(&b->mu);
        if (atomic_load(&b->stopping) || atomic_load(&b->device_unplugged)) {
            pthread_mutex_unlock(&b->mu);
            return NULL;
        }
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_nsec += 5000000L; /* 5ms */
        if (ts.tv_nsec >= 1000000000L) {
            ts.tv_sec += 1;
            ts.tv_nsec -= 1000000000L;
        }
        (void)pthread_cond_timedwait(&b->cv_tx_slot, &b->mu, &ts);
        pthread_mutex_unlock(&b->mu);
    }
}

static void on_bpf_frame(const uint8_t *frame, size_t frame_len, void *ctx) {
    rndis_bridge_t *b = (rndis_bridge_t *)ctx;
    if (atomic_load(&b->stopping) || atomic_load(&b->device_unplugged)) {
        return;
    }

    rndis_tx_slot_t *slot = acquire_tx_slot(b);
    if (!slot) {
        return;
    }

    size_t packed_len = 0;
    int rc = rndis_pack_packet(
        frame,
        frame_len,
        b->dev_max_transfer_size,
        slot->buf,
        slot->cap,
        &packed_len
    );
    if (rc != RNDIS_OK) {
        atomic_fetch_add(&b->drops, 1);
        atomic_store(&slot->in_use, 0);
        return;
    }

    libusb_fill_bulk_transfer(
        slot->transfer,
        b->usb_handle,
        b->dev.ep_bulk_out,
        slot->buf,
        (int)packed_len,
        on_tx_complete,
        slot,
        1000
    );
    /* Required for USB 2.0 512B / USB 3.x 1024B multiples to prevent dwc3 stalls */
    slot->transfer->flags = LIBUSB_TRANSFER_ADD_ZERO_PACKET;

    atomic_fetch_add(&b->in_flight_count, 1);
    int r = libusb_submit_transfer(slot->transfer);
    if (r != 0) {
        if (bridge_debug_enabled()) {
            fprintf(stderr, "[DEBUG] TX submit failed: %d (%s) len=%zu\n",
                    r, libusb_error_name(r), packed_len);
            fflush(stderr);
        }
        atomic_fetch_sub(&b->in_flight_count, 1);
        atomic_store(&slot->in_use, 0);
        atomic_fetch_add(&b->drops, 1);
        if (r == LIBUSB_ERROR_NO_DEVICE) {
            atomic_store(&b->device_unplugged, 1);
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected on TX submit");
        }
    }
}

/* ---- Thread 1: libusb event loop & serial RNDIS control ---- */

static void cancel_all_transfers(rndis_bridge_t *b) {
    if (b->ctrl_transfer && b->ctrl_in_flight) {
        (void)libusb_cancel_transfer(b->ctrl_transfer);
    }
    if (b->intr_transfer && b->intr_in_flight) {
        (void)libusb_cancel_transfer(b->intr_transfer);
    }
    for (int i = 0; i < RNDIS_TRANSFER_POOL_SIZE; i++) {
        if (b->rx_pool[i].transfer && b->rx_pool[i].in_flight) {
            (void)libusb_cancel_transfer(b->rx_pool[i].transfer);
        }
        if (b->tx_pool[i].transfer && atomic_load(&b->tx_pool[i].in_use)) {
            (void)libusb_cancel_transfer(b->tx_pool[i].transfer);
        }
    }
}

static void *usb_thread_main(void *arg) {
    rndis_bridge_t *b = (rndis_bridge_t *)arg;

    b->ctrl_state = CTRL_STATE_INIT_SEND;
    submit_intr_transfer(b);
    ctrl_start_next_step(b);

    while (!atomic_load(&b->stopping)) {
        struct timeval tv = { .tv_sec = 0, .tv_usec = 100000 };
        int r = libusb_handle_events_timeout_completed(b->usb_ctx, &tv, NULL);
        if (r == LIBUSB_ERROR_NO_DEVICE) {
            atomic_store(&b->device_unplugged, 1);
            report_fatal(b, RNDIS_ERR_NO_DEVICE, "USB device disconnected");
            break;
        }
        if (atomic_load(&b->device_unplugged)) {
            break;
        }
        if (b->ctrl_state == CTRL_STATE_RUNNING && !b->ctrl_in_flight) {
            ctrl_start_next_step(b);
        } else if (b->ctrl_need_get_resp && !b->ctrl_in_flight) {
            ctrl_submit_get_resp(b, 1500);
        }
    }

    /* Deterministic shutdown phase inside Thread 1 */
    if (!atomic_load(&b->device_unplugged) && b->handshake_rc == RNDIS_OK && !b->halt_sent) {
        if (b->ctrl_in_flight) {
            (void)libusb_cancel_transfer(b->ctrl_transfer);
            int64_t wait_end = now_ms() + 150;
            while (b->ctrl_in_flight && now_ms() < wait_end) {
                struct timeval tv = { .tv_sec = 0, .tv_usec = 20000 };
                (void)libusb_handle_events_timeout_completed(b->usb_ctx, &tv, NULL);
            }
        }
        if (!b->ctrl_in_flight) {
            b->halt_sent = 1;
            b->ctrl_state = CTRL_STATE_HALT_SEND;
            uint8_t hmsg[12];
            size_t hlen = rndis_build_halt(++b->next_request_id, hmsg, sizeof(hmsg));
            ctrl_submit_send(b, hmsg, hlen, 200);
            int64_t halt_end = now_ms() + 250;
            while (!b->halt_done && b->ctrl_in_flight && now_ms() < halt_end) {
                struct timeval tv = { .tv_sec = 0, .tv_usec = 20000 };
                (void)libusb_handle_events_timeout_completed(b->usb_ctx, &tv, NULL);
            }
        }
    }

    cancel_all_transfers(b);

    int64_t drain_end = now_ms() + 1000;
    while (atomic_load(&b->in_flight_count) > 0 && now_ms() < drain_end) {
        struct timeval tv = { .tv_sec = 0, .tv_usec = 20000 };
        (void)libusb_handle_events_timeout_completed(b->usb_ctx, &tv, NULL);
    }

    return NULL;
}

/* ---- Thread 2: BPF non-blocking kqueue() read loop (with select() fallback) ---- */

static void drain_bpf_fd(rndis_bridge_t *b) {
    int dbg = bridge_debug_enabled();
    for (;;) {
        ssize_t n = read(b->bpf_fd, b->bpf_read_buf, b->bpf_blen);
        if (n > 0) {
            size_t parsed = rndis_parse_bpf_chunk(b->bpf_read_buf, (size_t)n, on_bpf_frame, b);
            if (dbg) {
                uint32_t cnt = atomic_fetch_add(&g_dbg_bpf_reads, 1);
                if (cnt < 5) {
                    fprintf(stderr, "[DEBUG] BPF read #%u: %zd bytes, %zu frame(s)\n",
                            cnt + 1, n, parsed);
                    fflush(stderr);
                }
            }
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            break;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            if (dbg && n < 0) {
                fprintf(stderr, "[DEBUG] BPF read error: errno=%d (%s)\n",
                        errno, strerror(errno));
                fflush(stderr);
            }
            break;
        }
    }
}

static void *bpf_thread_main(void *arg) {
    rndis_bridge_t *b = (rndis_bridge_t *)arg;
    int dbg = bridge_debug_enabled();

    int kq = kqueue();
    int use_kqueue = 0;

    if (kq >= 0) {
        struct kevent changelist[2];
        struct kevent receipts[2];
        EV_SET(&changelist[0], (uintptr_t)b->bpf_fd, EVFILT_READ,
               EV_ADD | EV_ENABLE | EV_RECEIPT, 0, 0, NULL);
        EV_SET(&changelist[1], (uintptr_t)b->stop_pipe[0], EVFILT_READ,
               EV_ADD | EV_ENABLE | EV_RECEIPT, 0, 0, NULL);
        int reg = kevent(kq, changelist, 2, receipts, 2, NULL);
        if (reg == 2 &&
            (receipts[0].flags & EV_ERROR) && receipts[0].data == 0 &&
            (receipts[1].flags & EV_ERROR) && receipts[1].data == 0) {
            use_kqueue = 1;
        } else {
            if (dbg) {
                fprintf(stderr,
                        "[DEBUG] kqueue registration failed (reg=%d, bpf_err=%ld, pipe_err=%ld), falling back to select()\n",
                        reg,
                        (reg >= 1) ? (long)receipts[0].data : (long)errno,
                        (reg >= 2) ? (long)receipts[1].data : (long)errno);
                fflush(stderr);
            }
            close(kq);
            kq = -1;
        }
    }

    if (dbg) {
        fprintf(stderr, "[DEBUG] bpf_thread_main started: backend=%s bpf_blen=%u\n",
                use_kqueue ? "kqueue" : "select", b->bpf_blen);
        fflush(stderr);
    }

    if (use_kqueue) {
        struct kevent events[4];
        while (!atomic_load(&b->stopping)) {
            int nev = kevent(kq, NULL, 0, events, 4, NULL);
            if (nev < 0) {
                if (errno == EINTR) {
                    continue;
                }
                if (dbg) {
                    fprintf(stderr, "[DEBUG] kevent wait error: errno=%d (%s)\n",
                            errno, strerror(errno));
                    fflush(stderr);
                }
                break;
            }
            int should_stop = 0;
            for (int i = 0; i < nev; i++) {
                if (events[i].ident == (uintptr_t)b->stop_pipe[0]) {
                    should_stop = 1;
                    break;
                }
                if (events[i].ident == (uintptr_t)b->bpf_fd) {
                    drain_bpf_fd(b);
                }
            }
            if (should_stop) {
                break;
            }
        }
        close(kq);
    } else {
        /* Fallback: select() avoids Darwin poll() POLLNVAL bug on /dev/bpf* */
        int nfds = ((b->bpf_fd > b->stop_pipe[0]) ? b->bpf_fd : b->stop_pipe[0]) + 1;
        while (!atomic_load(&b->stopping)) {
            fd_set readfds;
            FD_ZERO(&readfds);
            FD_SET(b->bpf_fd, &readfds);
            FD_SET(b->stop_pipe[0], &readfds);

            int sr = select(nfds, &readfds, NULL, NULL, NULL);
            if (sr < 0) {
                if (errno == EINTR) {
                    continue;
                }
                if (dbg) {
                    fprintf(stderr, "[DEBUG] select error: errno=%d (%s)\n",
                            errno, strerror(errno));
                    fflush(stderr);
                }
                break;
            }
            if (FD_ISSET(b->stop_pipe[0], &readfds)) {
                break;
            }
            if (FD_ISSET(b->bpf_fd, &readfds)) {
                drain_bpf_fd(b);
            }
        }
    }

    return NULL;
}

/* ---- Public API ---- */

static void free_transfer_pools(rndis_bridge_t *b) {
    if (b->ctrl_transfer) {
        libusb_free_transfer(b->ctrl_transfer);
        b->ctrl_transfer = NULL;
    }
    if (b->intr_transfer) {
        libusb_free_transfer(b->intr_transfer);
        b->intr_transfer = NULL;
    }
    for (int i = 0; i < RNDIS_TRANSFER_POOL_SIZE; i++) {
        if (b->rx_pool[i].transfer) {
            libusb_free_transfer(b->rx_pool[i].transfer);
            b->rx_pool[i].transfer = NULL;
        }
        if (b->rx_pool[i].buf) {
            free(b->rx_pool[i].buf);
            b->rx_pool[i].buf = NULL;
        }
        if (b->tx_pool[i].transfer) {
            libusb_free_transfer(b->tx_pool[i].transfer);
            b->tx_pool[i].transfer = NULL;
        }
        if (b->tx_pool[i].buf) {
            free(b->tx_pool[i].buf);
            b->tx_pool[i].buf = NULL;
        }
    }
}

int rndis_bridge_start(
    const rndis_usb_candidate_t *target,
    rndis_fatal_error_cb fatal_cb,
    void *user_ctx,
    rndis_bridge_t **out_bridge,
    rndis_bridge_info_t *out_info
) {
    if (!target || !out_bridge || !out_info) {
        return RNDIS_ERR_INVALID_ARG;
    }
    *out_bridge = NULL;
    memset(out_info, 0, sizeof(*out_info));

    rndis_bridge_t *b = (rndis_bridge_t *)calloc(1, sizeof(*b));
    if (!b) {
        return RNDIS_ERR_USB;
    }

    b->bpf_fd = -1;
    b->stop_pipe[0] = -1;
    b->stop_pipe[1] = -1;
    b->fatal_cb = fatal_cb;
    b->fatal_ctx = user_ctx;
    b->handshake_rc = RNDIS_ERR_HANDSHAKE;

    atomic_init(&b->stopping, 0);
    atomic_init(&b->device_unplugged, 0);
    atomic_init(&b->fatal_reported, 0);
    atomic_init(&b->in_flight_count, 0);
    atomic_init(&b->thread1_started, 0);
    atomic_init(&b->thread2_started, 0);
    atomic_init(&b->rx_bytes, 0);
    atomic_init(&b->tx_bytes, 0);
    atomic_init(&b->rx_packets, 0);
    atomic_init(&b->tx_packets, 0);
    atomic_init(&b->drops, 0);

    pthread_mutex_init(&b->mu, NULL);
    pthread_cond_init(&b->cv_handshake, NULL);
    pthread_cond_init(&b->cv_tx_slot, NULL);

    if (pipe(b->stop_pipe) != 0) {
        pthread_mutex_destroy(&b->mu);
        pthread_cond_destroy(&b->cv_handshake);
        pthread_cond_destroy(&b->cv_tx_slot);
        free(b);
        return RNDIS_ERR_THREAD;
    }

    int rc = RNDIS_OK;

    if (libusb_init(&b->usb_ctx) != 0 || !b->usb_ctx) {
        rc = RNDIS_ERR_USB;
        goto fail;
    }

    rc = rndis_usb_open_and_claim(b->usb_ctx, target, &b->usb_handle, &b->dev);
    if (rc != RNDIS_OK) {
        goto fail;
    }
    b->claimed_ctrl = 1;
    b->claimed_data = 1;

    b->ctrl_transfer = libusb_alloc_transfer(0);
    if (!b->ctrl_transfer) {
        rc = RNDIS_ERR_USB;
        goto fail;
    }
    if (b->dev.ep_intr_in != 0) {
        b->intr_transfer = libusb_alloc_transfer(0);
        if (!b->intr_transfer) {
            rc = RNDIS_ERR_USB;
            goto fail;
        }
    }

    /* Save & enforce 6 net.link.fake sysctls before creating feth pair */
    rc = rndis_sysctls_save_and_enforce(&b->orig_sysctls);
    if (rc != RNDIS_OK) {
        goto fail;
    }

    /* Launch Thread 1 for serial RNDIS handshake & event loop */
    if (pthread_create(&b->thread1, NULL, usb_thread_main, b) != 0) {
        rc = RNDIS_ERR_THREAD;
        goto fail;
    }
    atomic_store(&b->thread1_started, 1);

    /* Wait for handshake completion (up to 6s) */
    pthread_mutex_lock(&b->mu);
    struct timespec hs_deadline;
    clock_gettime(CLOCK_REALTIME, &hs_deadline);
    hs_deadline.tv_sec += 6;
    while (!b->handshake_done) {
        int wr = pthread_cond_timedwait(&b->cv_handshake, &b->mu, &hs_deadline);
        if (wr == ETIMEDOUT) {
            break;
        }
    }
    int hs_done = b->handshake_done;
    int hs_rc = b->handshake_rc;
    pthread_mutex_unlock(&b->mu);

    if (!hs_done || hs_rc != RNDIS_OK) {
        rc = hs_done ? hs_rc : RNDIS_ERR_HANDSHAKE;
        goto fail;
    }

    /* Create feth pair, assign host_mac, MTU 1500, IFF_UP, verify IFM_ACTIVE */
    rc = rndis_feth_create_pair(b->host_mac, b->host_if, b->bpf_if);
    if (rc != RNDIS_OK) {
        goto fail;
    }
    b->feth_created = 1;

    /* Open & configure BPF on fethY */
    rc = rndis_bpf_open_and_configure(b->bpf_if, &b->bpf_fd, &b->bpf_blen);
    if (rc != RNDIS_OK) {
        goto fail;
    }
    b->bpf_read_buf = (uint8_t *)malloc(b->bpf_blen);
    if (!b->bpf_read_buf) {
        rc = RNDIS_ERR_BPF;
        goto fail;
    }

    /* Allocate TX pool and start RX pipeline */
    rc = alloc_tx_pool(b);
    if (rc != RNDIS_OK) {
        goto fail;
    }
    rc = start_rx_pool(b);
    if (rc != RNDIS_OK) {
        goto fail;
    }

    /* Launch Thread 2 (BPF read loop) */
    if (pthread_create(&b->thread2, NULL, bpf_thread_main, b) != 0) {
        rc = RNDIS_ERR_THREAD;
        goto fail;
    }
    atomic_store(&b->thread2_started, 1);

    strlcpy(out_info->host_if, b->host_if, sizeof(out_info->host_if));
    strlcpy(out_info->bpf_if, b->bpf_if, sizeof(out_info->bpf_if));
    memcpy(out_info->host_mac, b->host_mac, 6);
    out_info->dev_max_transfer_size = b->dev_max_transfer_size;
    out_info->max_packets_per_transfer = b->max_packets_per_transfer;
    out_info->original_sysctls = b->orig_sysctls;

    *out_bridge = b;
    return RNDIS_OK;

fail:
    (void)rndis_bridge_stop(b, 0);
    return rc;
}

void rndis_bridge_read_stats(
    const rndis_bridge_t *bridge,
    rndis_bridge_stats_t *out_stats
) {
    if (!out_stats) {
        return;
    }
    if (!bridge) {
        memset(out_stats, 0, sizeof(*out_stats));
        return;
    }
    out_stats->rx_bytes = atomic_load(&bridge->rx_bytes);
    out_stats->tx_bytes = atomic_load(&bridge->tx_bytes);
    out_stats->rx_packets = atomic_load(&bridge->rx_packets);
    out_stats->tx_packets = atomic_load(&bridge->tx_packets);
    out_stats->drops = atomic_load(&bridge->drops);
}

int rndis_bridge_stop(rndis_bridge_t *bridge, int device_unplugged) {
    if (!bridge) {
        return RNDIS_OK;
    }

    if (device_unplugged) {
        atomic_store(&bridge->device_unplugged, 1);
    }

    /* 1. Wake Thread 2 via stop_pipe[1] and join */
    atomic_store(&bridge->stopping, 1);
    if (bridge->stop_pipe[1] >= 0) {
        uint8_t byte = 1;
        (void)write(bridge->stop_pipe[1], &byte, 1);
    }
    pthread_mutex_lock(&bridge->mu);
    pthread_cond_broadcast(&bridge->cv_tx_slot);
    pthread_mutex_unlock(&bridge->mu);

    if (atomic_load(&bridge->thread2_started)) {
        (void)pthread_join(bridge->thread2, NULL);
        atomic_store(&bridge->thread2_started, 0);
    }

    /* 2. Interrupt Thread 1 event loop and join (performs HALT + cancel + drain) */
    if (bridge->usb_ctx) {
        libusb_interrupt_event_handler(bridge->usb_ctx);
    }
    if (atomic_load(&bridge->thread1_started)) {
        (void)pthread_join(bridge->thread1, NULL);
        atomic_store(&bridge->thread1_started, 0);
    }

    /* 3. Free pools, release interfaces, close USB/BPF/pipes */
    free_transfer_pools(bridge);

    if (bridge->usb_handle) {
        rndis_usb_release_and_close(
            bridge->usb_handle,
            bridge->dev.ctrl_interface,
            bridge->dev.data_interface,
            bridge->claimed_ctrl,
            bridge->claimed_data
        );
        bridge->usb_handle = NULL;
    }
    if (bridge->usb_ctx) {
        libusb_exit(bridge->usb_ctx);
        bridge->usb_ctx = NULL;
    }

    if (bridge->bpf_read_buf) {
        free(bridge->bpf_read_buf);
        bridge->bpf_read_buf = NULL;
    }
    if (bridge->bpf_fd >= 0) {
        close(bridge->bpf_fd);
        bridge->bpf_fd = -1;
    }
    if (bridge->stop_pipe[0] >= 0) {
        close(bridge->stop_pipe[0]);
        bridge->stop_pipe[0] = -1;
    }
    if (bridge->stop_pipe[1] >= 0) {
        close(bridge->stop_pipe[1]);
        bridge->stop_pipe[1] = -1;
    }

    /* 4. Destroy feth pair and restore sysctls if idle */
    if (bridge->feth_created) {
        (void)rndis_feth_destroy_pair(bridge->host_if, bridge->bpf_if);
        bridge->feth_created = 0;
    }
    if (bridge->orig_sysctls.valid) {
        (void)rndis_sysctls_restore_if_idle(&bridge->orig_sysctls);
    }

    pthread_mutex_destroy(&bridge->mu);
    pthread_cond_destroy(&bridge->cv_handshake);
    pthread_cond_destroy(&bridge->cv_tx_slot);

    free(bridge);
    return RNDIS_OK;
}
