#include "rndis_internal.h"

#include <errno.h>
#include <fcntl.h>
#include <net/bpf.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/if_media.h>
#include <spawn.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

#ifndef IF_FAKE_S_CMD_SET_PEER
#define IF_FAKE_S_CMD_SET_PEER 1
#endif

struct if_fake_request {
    uint64_t iffr_reserved[4];           /* 32 bytes, offset 0x00 */
    union {
        char     iffru_buf[128];         /* 128 bytes, total == 160 (0xa0) */
        char     iffru_peer_name[IFNAMSIZ]; /* offset 0x20 */
        uint32_t iffru_dequeue_stall;
    } iffr_u;
};

_Static_assert(sizeof(struct if_fake_request) == 0xa0,
               "XNU if_fake_request must be exactly 160 bytes (0xa0)");

size_t rndis_if_fake_request_size(void) {
    return sizeof(struct if_fake_request);
}

/* ---- sysctl management ---- */

static int read_sysctl_i32(const char *name, int32_t *out_val) {
    int32_t val = 0;
    size_t len = sizeof(val);
    if (sysctlbyname(name, &val, &len, NULL, 0) != 0) {
        return -errno;
    }
    if (out_val) {
        *out_val = val;
    }
    return 0;
}

static int write_sysctl_i32(const char *name, int32_t val) {
    if (sysctlbyname(name, NULL, NULL, &val, sizeof(val)) != 0) {
        return -errno;
    }
    return 0;
}

int rndis_sysctls_save_and_enforce(rndis_fake_sysctls_t *out_orig) {
    if (!out_orig) {
        return RNDIS_ERR_INVALID_ARG;
    }
    memset(out_orig, 0, sizeof(*out_orig));

    struct {
        const char *name;
        int32_t desired;
        int32_t *orig_slot;
        uint32_t bit;
    } targets[6] = {
        { "net.link.fake.hwcsum",         0, &out_orig->hwcsum,         RNDIS_SYSCTL_BIT_HWCSUM },
        { "net.link.fake.bsd_mode",       1, &out_orig->bsd_mode,       RNDIS_SYSCTL_BIT_BSD_MODE },
        { "net.link.fake.nxattach",       0, &out_orig->nxattach,       RNDIS_SYSCTL_BIT_NXATTACH },
        { "net.link.fake.tso_support",    0, &out_orig->tso_support,    RNDIS_SYSCTL_BIT_TSO_SUPPORT },
        { "net.link.fake.fcs",            0, &out_orig->fcs,            RNDIS_SYSCTL_BIT_FCS },
        { "net.link.fake.trailer_length", 0, &out_orig->trailer_length, RNDIS_SYSCTL_BIT_TRAILER_LENGTH },
    };

    for (int i = 0; i < 6; i++) {
        int rc = read_sysctl_i32(targets[i].name, targets[i].orig_slot);
        if (rc == -ENOENT) {
            continue;
        }
        if (rc != 0) {
            return RNDIS_ERR_SYSCTL;
        }
        out_orig->present_mask |= targets[i].bit;
    }
    out_orig->valid = 1;

    for (int i = 0; i < 6; i++) {
        if ((out_orig->present_mask & targets[i].bit) == 0) {
            continue;
        }
        if (*targets[i].orig_slot != targets[i].desired) {
            int rc = write_sysctl_i32(targets[i].name, targets[i].desired);
            if (rc != 0 && rc != -ENOENT) {
                return RNDIS_ERR_SYSCTL;
            }
        }
    }

    return RNDIS_OK;
}

static int has_any_feth_interface(void) {
    struct if_nameindex *list = if_nameindex();
    if (!list) {
        return 1; /* Fail safe: do not restore if we cannot inspect */
    }
    int found = 0;
    for (struct if_nameindex *it = list; it->if_index != 0 || it->if_name != NULL; it++) {
        if (it->if_name && strncmp(it->if_name, "feth", 4) == 0) {
            found = 1;
            break;
        }
    }
    if_freenameindex(list);
    return found;
}

int rndis_sysctls_restore_if_idle(const rndis_fake_sysctls_t *orig) {
    if (!orig || !orig->valid) {
        return RNDIS_OK;
    }
    if (has_any_feth_interface()) {
        return RNDIS_OK;
    }

    uint32_t mask = orig->present_mask != 0 ? orig->present_mask : RNDIS_SYSCTL_MASK_ALL;
    struct {
        const char *name;
        int32_t value;
        uint32_t bit;
    } targets[6] = {
        { "net.link.fake.hwcsum",         orig->hwcsum,         RNDIS_SYSCTL_BIT_HWCSUM },
        { "net.link.fake.bsd_mode",       orig->bsd_mode,       RNDIS_SYSCTL_BIT_BSD_MODE },
        { "net.link.fake.nxattach",       orig->nxattach,       RNDIS_SYSCTL_BIT_NXATTACH },
        { "net.link.fake.tso_support",    orig->tso_support,    RNDIS_SYSCTL_BIT_TSO_SUPPORT },
        { "net.link.fake.fcs",            orig->fcs,            RNDIS_SYSCTL_BIT_FCS },
        { "net.link.fake.trailer_length", orig->trailer_length, RNDIS_SYSCTL_BIT_TRAILER_LENGTH },
    };

    int rc = RNDIS_OK;
    for (int i = 0; i < 6; i++) {
        if ((mask & targets[i].bit) == 0) {
            continue;
        }
        int wrc = write_sysctl_i32(targets[i].name, targets[i].value);
        if (wrc != 0 && wrc != -ENOENT) {
            rc = RNDIS_ERR_SYSCTL;
        }
    }
    return rc;
}

/* ---- feth creation / peer binding / teardown ---- */

static int if_create_named(int sock, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    if (ioctl(sock, SIOCIFCREATE, &ifr) < 0) {
        return -errno;
    }
    return 0;
}

static int if_destroy_named(int sock, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    if (ioctl(sock, SIOCIFDESTROY, &ifr) < 0) {
        return -errno;
    }
    return 0;
}

static int if_set_peer_ioctl(int sock, const char *src, const char *peer) {
    struct if_fake_request ffr;
    memset(&ffr, 0, sizeof(ffr));
    strlcpy(ffr.iffr_u.iffru_peer_name, peer, sizeof(ffr.iffr_u.iffru_peer_name));

    struct ifdrv ifd;
    memset(&ifd, 0, sizeof(ifd));
    strlcpy(ifd.ifd_name, src, sizeof(ifd.ifd_name));
    ifd.ifd_cmd = IF_FAKE_S_CMD_SET_PEER;
    ifd.ifd_len = sizeof(ffr);
    ifd.ifd_data = &ffr;

    if (ioctl(sock, SIOCSDRVSPEC, &ifd) < 0) {
        return -errno;
    }
    return 0;
}

static int if_set_peer_ifconfig_fallback(const char *src, const char *peer) {
    pid_t pid = 0;
    char *argv[] = {
        (char *)"/sbin/ifconfig",
        (char *)src,
        (char *)"peer",
        (char *)peer,
        NULL
    };
    int rc = posix_spawn(&pid, "/sbin/ifconfig", NULL, NULL, argv, environ);
    if (rc != 0) {
        return -rc;
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) {
            return -errno;
        }
    }
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        return RNDIS_ERR_FETH;
    }
    return 0;
}

static int if_set_lladdr(int sock, const char *name, const uint8_t mac[6]) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    ifr.ifr_addr.sa_len = 6;
    ifr.ifr_addr.sa_family = AF_LINK;
    memcpy(ifr.ifr_addr.sa_data, mac, 6);
    if (ioctl(sock, SIOCSIFLLADDR, &ifr) < 0) {
        return -errno;
    }
    return 0;
}

static int if_set_mtu(int sock, const char *name, int mtu) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    ifr.ifr_mtu = mtu;
    if (ioctl(sock, SIOCSIFMTU, &ifr) < 0) {
        return -errno;
    }
    return 0;
}

static int if_set_up(int sock, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    if (ioctl(sock, SIOCGIFFLAGS, &ifr) < 0) {
        return -errno;
    }
    ifr.ifr_flags |= IFF_UP;
    if (ioctl(sock, SIOCSIFFLAGS, &ifr) < 0) {
        return -errno;
    }
    return 0;
}

static int if_is_media_active(int sock, const char *name) {
    struct ifmediareq ifm;
    memset(&ifm, 0, sizeof(ifm));
    strlcpy(ifm.ifm_name, name, sizeof(ifm.ifm_name));
    if (ioctl(sock, SIOCGIFMEDIA, &ifm) < 0) {
        return 0;
    }
    return ((ifm.ifm_status & IFM_AVALID) && (ifm.ifm_status & IFM_ACTIVE)) ? 1 : 0;
}

int rndis_feth_create_pair(
    const uint8_t host_mac[6],
    char out_host_if[16],
    char out_bpf_if[16]
) {
    if (!host_mac || !out_host_if || !out_bpf_if) {
        return RNDIS_ERR_INVALID_ARG;
    }

    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) {
        return RNDIS_ERR_FETH;
    }

    char host_name[16];
    char bpf_name[16];
    int created = 0;

    for (int unit = RNDIS_FETH_UNIT_START; unit <= RNDIS_FETH_UNIT_END; unit += 2) {
        snprintf(host_name, sizeof(host_name), "feth%d", unit);
        snprintf(bpf_name, sizeof(bpf_name), "feth%d", unit + 1);

        int r1 = if_create_named(sock, host_name);
        if (r1 == -EEXIST) {
            continue;
        }
        if (r1 != 0) {
            close(sock);
            return RNDIS_ERR_FETH;
        }

        int r2 = if_create_named(sock, bpf_name);
        if (r2 == -EEXIST) {
            (void)if_destroy_named(sock, host_name);
            continue;
        }
        if (r2 != 0) {
            (void)if_destroy_named(sock, host_name);
            close(sock);
            return RNDIS_ERR_FETH;
        }

        created = 1;
        break;
    }

    if (!created) {
        close(sock);
        return RNDIS_ERR_FETH;
    }

    int peer_rc = if_set_peer_ioctl(sock, host_name, bpf_name);
    if (peer_rc != 0 && peer_rc != -EPERM && peer_rc != -EACCES) {
        peer_rc = if_set_peer_ifconfig_fallback(host_name, bpf_name);
    }
    if (peer_rc != 0) {
        goto fail;
    }

    /* Assign host_mac only to fethX; fethY keeps its distinct kernel MAC */
    if (if_set_lladdr(sock, host_name, host_mac) != 0) {
        goto fail;
    }

    if (if_set_mtu(sock, host_name, RNDIS_FETH_MTU) != 0 ||
        if_set_mtu(sock, bpf_name, RNDIS_FETH_MTU) != 0) {
        goto fail;
    }

    if (if_set_up(sock, host_name) != 0 ||
        if_set_up(sock, bpf_name) != 0) {
        goto fail;
    }

    /* Verify link carrier is active (poll briefly in case of async transition) */
    int active = 0;
    for (int i = 0; i < 20; i++) {
        if (if_is_media_active(sock, host_name) && if_is_media_active(sock, bpf_name)) {
            active = 1;
            break;
        }
        usleep(10000);
    }
    if (!active) {
        goto fail;
    }

    strlcpy(out_host_if, host_name, 16);
    strlcpy(out_bpf_if, bpf_name, 16);
    close(sock);
    return RNDIS_OK;

fail:
    (void)if_destroy_named(sock, host_name);
    (void)if_destroy_named(sock, bpf_name);
    close(sock);
    return RNDIS_ERR_FETH;
}

int rndis_feth_destroy_pair(const char *host_if, const char *bpf_if) {
    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) {
        return RNDIS_ERR_FETH;
    }

    int rc = RNDIS_OK;
    if (host_if && host_if[0] != '\0' && if_nametoindex(host_if) != 0) {
        if (if_destroy_named(sock, host_if) != 0) {
            rc = RNDIS_ERR_FETH;
        }
    }
    if (bpf_if && bpf_if[0] != '\0' && if_nametoindex(bpf_if) != 0) {
        if (if_destroy_named(sock, bpf_if) != 0) {
            rc = RNDIS_ERR_FETH;
        }
    }

    close(sock);
    return rc;
}

/* ---- BPF strict init order & chunk parser ---- */

int rndis_bpf_open_and_configure(
    const char *bpf_if,
    int *out_fd,
    uint32_t *out_blen
) {
    if (!bpf_if || bpf_if[0] == '\0' || !out_fd || !out_blen) {
        return RNDIS_ERR_INVALID_ARG;
    }

    /* 1. Open first available /dev/bpf0..255 */
    int fd = -1;
    char path[32];
    for (int i = 0; i < 256; i++) {
        snprintf(path, sizeof(path), "/dev/bpf%d", i);
        fd = open(path, O_RDWR);
        if (fd >= 0) {
            break;
        }
        if (errno != EBUSY && errno != EACCES) {
            break;
        }
    }
    if (fd < 0) {
        return RNDIS_ERR_BPF;
    }

    /* 2. BIOCSBLEN BEFORE BIOCSETIF, read back actual blen */
    u_int blen = RNDIS_BPF_TARGET_BLEN;
    if (ioctl(fd, BIOCSBLEN, &blen) < 0) {
        /* Fallback to reading default buffer length */
        if (ioctl(fd, BIOCGBLEN, &blen) < 0 || blen == 0) {
            close(fd);
            return RNDIS_ERR_BPF;
        }
    } else {
        u_int actual = 0;
        if (ioctl(fd, BIOCGBLEN, &actual) == 0 && actual > 0) {
            blen = actual;
        }
    }

    /* 3. BIOCSHDRCMPLT=1, BIOCSSEESENT=0 */
    u_int one = 1;
    u_int zero = 0;
    if (ioctl(fd, BIOCSHDRCMPLT, &one) < 0 ||
        ioctl(fd, BIOCSSEESENT, &zero) < 0) {
        close(fd);
        return RNDIS_ERR_BPF;
    }

    /* 4. BIOCSETIF to fethY */
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, bpf_if, sizeof(ifr.ifr_name));
    if (ioctl(fd, BIOCSETIF, &ifr) < 0) {
        close(fd);
        return RNDIS_ERR_BPF;
    }

    /* 5. BIOCPROMISC and BIOCIMMEDIATE=1 AFTER BIOCSETIF */
    if (ioctl(fd, BIOCPROMISC, NULL) < 0 ||
        ioctl(fd, BIOCIMMEDIATE, &one) < 0) {
        close(fd);
        return RNDIS_ERR_BPF;
    }

    /* 6. Set O_NONBLOCK */
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        close(fd);
        return RNDIS_ERR_BPF;
    }

    *out_fd = fd;
    *out_blen = (uint32_t)blen;
    return RNDIS_OK;
}

/* XNU SIZEOF_BPF_HDR is 18 bytes while sizeof(struct bpf_hdr) is 20 due to tail padding. */
#define RNDIS_BPF_HDR_MIN_SIZE \
    (offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(((struct bpf_hdr *)0)->bh_hdrlen))

size_t rndis_parse_bpf_chunk(
    const uint8_t *buf,
    size_t len,
    rndis_frame_cb on_frame,
    void *ctx
) {
    if (!buf || len < RNDIS_BPF_HDR_MIN_SIZE) {
        return 0;
    }

    size_t count = 0;
    size_t offset = 0;

    while (offset < len) {
        size_t remaining = len - offset;
        if (remaining < RNDIS_BPF_HDR_MIN_SIZE) {
            break;
        }

        struct bpf_hdr bh;
        memset(&bh, 0, sizeof(bh));
        memcpy(&bh, buf + offset, RNDIS_BPF_HDR_MIN_SIZE);

        if (bh.bh_hdrlen < RNDIS_BPF_HDR_MIN_SIZE) {
            break;
        }
        if ((size_t)bh.bh_hdrlen > remaining) {
            break;
        }
        if ((size_t)bh.bh_caplen > remaining - (size_t)bh.bh_hdrlen) {
            break;
        }

        const uint8_t *frame = buf + offset + bh.bh_hdrlen;
        if (bh.bh_caplen > 0 && on_frame) {
            on_frame(frame, (size_t)bh.bh_caplen, ctx);
        }
        count++;

        size_t step = (size_t)BPF_WORDALIGN((size_t)bh.bh_hdrlen + (size_t)bh.bh_caplen);
        if (step == 0 || step > remaining) {
            break;
        }
        offset += step;
    }

    return count;
}
