#ifndef RNDIS_BRIDGE_H
#define RNDIS_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum rndis_error {
    RNDIS_OK = 0,
    RNDIS_ERR_INVALID_ARG = -1,
    RNDIS_ERR_NO_DEVICE = -2,
    RNDIS_ERR_BUSY_KERNEL_DRIVER = -3,
    RNDIS_ERR_USB = -4,
    RNDIS_ERR_HANDSHAKE = -5,
    RNDIS_ERR_FETH = -6,
    RNDIS_ERR_BPF = -7,
    RNDIS_ERR_THREAD = -8,
    RNDIS_ERR_SYSCTL = -9
} rndis_error_t;

typedef struct rndis_usb_candidate {
    uint16_t vid;
    uint16_t pid;
    uint32_t location_id;
    uint8_t bus_number;
    uint8_t device_address;
    int32_t ctrl_interface;
    int32_t data_interface;
    int32_t data_altsetting;
    uint8_t ep_intr_in;
    uint8_t ep_bulk_in;
    uint8_t ep_bulk_out;
    uint16_t bulk_out_max_packet;
    int32_t is_native_ncm_ecm;
    int32_t kernel_driver_active;
    char serial[128];
    char product[128];
} rndis_usb_candidate_t;

#define RNDIS_SYSCTL_BIT_HWCSUM         (1u << 0)
#define RNDIS_SYSCTL_BIT_BSD_MODE       (1u << 1)
#define RNDIS_SYSCTL_BIT_NXATTACH       (1u << 2)
#define RNDIS_SYSCTL_BIT_TSO_SUPPORT    (1u << 3)
#define RNDIS_SYSCTL_BIT_FCS            (1u << 4)
#define RNDIS_SYSCTL_BIT_TRAILER_LENGTH (1u << 5)
#define RNDIS_SYSCTL_MASK_ALL           0x3Fu

typedef struct rndis_fake_sysctls {
    int32_t hwcsum;
    int32_t bsd_mode;
    int32_t nxattach;
    int32_t tso_support;
    int32_t fcs;
    int32_t trailer_length;
    int32_t valid;
    uint32_t present_mask;
} rndis_fake_sysctls_t;

typedef struct rndis_bridge_info {
    char host_if[16];
    char bpf_if[16];
    uint8_t host_mac[6];
    uint32_t dev_max_transfer_size;
    uint32_t max_packets_per_transfer;
    rndis_fake_sysctls_t original_sysctls;
} rndis_bridge_info_t;

typedef struct rndis_bridge_stats {
    uint64_t rx_bytes;
    uint64_t tx_bytes;
    uint64_t rx_packets;
    uint64_t tx_packets;
    uint64_t drops;
} rndis_bridge_stats_t;

typedef void (*rndis_fatal_error_cb)(int error_code, const char *reason, void *user_ctx);
typedef struct rndis_bridge rndis_bridge_t;
typedef void (*rndis_frame_cb)(const uint8_t *frame, size_t frame_len, void *ctx);

int rndis_scan_candidates(
    rndis_usb_candidate_t *out_list,
    size_t max_count,
    size_t *out_count
);

int rndis_bridge_start(
    const rndis_usb_candidate_t *target,
    rndis_fatal_error_cb fatal_cb,
    void *user_ctx,
    rndis_bridge_t **out_bridge,
    rndis_bridge_info_t *out_info
);

void rndis_bridge_read_stats(
    const rndis_bridge_t *bridge,
    rndis_bridge_stats_t *out_stats
);

int rndis_bridge_stop(rndis_bridge_t *bridge, int device_unplugged);

int rndis_feth_destroy_pair(const char *host_if, const char *bpf_if);

int rndis_sysctls_restore_if_idle(const rndis_fake_sysctls_t *orig);

int verify_peer_credentials(int client_fd, uint32_t *out_uid);

int ipc_activate_launchd_socket(const char *socket_name, int *out_fd);

int rndis_lookup_utun_owner(
    const char *utun_if,
    int32_t *out_pid,
    char *out_proc_name,
    size_t proc_name_cap,
    char *out_exec_path,
    size_t exec_path_cap
);

int rndis_usb_is_excluded_dock_vid(uint16_t vid);

int rndis_usb_should_exclude_ncm_ecm(uint16_t vid, int has_android_companion);

size_t rndis_unpack_packets(
    const uint8_t *buf,
    size_t len,
    rndis_frame_cb on_frame,
    void *ctx,
    uint64_t *out_drops
);

int rndis_pack_packet(
    const uint8_t *eth_frame,
    size_t eth_len,
    uint32_t dev_max_transfer_size,
    uint8_t *out_buf,
    size_t out_cap,
    size_t *out_len
);

int rndis_validate_host_mac(const uint8_t mac[6]);

size_t rndis_if_fake_request_size(void);

size_t rndis_parse_bpf_chunk(
    const uint8_t *buf,
    size_t len,
    rndis_frame_cb on_frame,
    void *ctx
);

#ifdef __cplusplus
}
#endif

#endif /* RNDIS_BRIDGE_H */
