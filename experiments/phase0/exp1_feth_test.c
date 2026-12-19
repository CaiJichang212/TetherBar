#include <arpa/inet.h>
#include <errno.h>
#include <net/if.h>
#include <net/if_media.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#ifndef IF_FAKE_S_CMD_SET_PEER
#define IF_FAKE_S_CMD_SET_PEER 1
#endif

struct if_fake_request {
    uint64_t iffr_reserved[4]; /* 32 bytes, offset 0x00 */
    union {
        char     iffru_buf[128];            /* 128 bytes, total == 160 (0xa0) */
        char     iffru_peer_name[IFNAMSIZ]; /* offset 0x20 */
        uint32_t iffru_dequeue_stall;
    } iffr_u;
};

_Static_assert(sizeof(struct if_fake_request) == 0xa0,
               "XNU if_fake_request must be exactly 160 bytes (0xa0)");

static int if_create(int fd, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    return ioctl(fd, SIOCIFCREATE, &ifr);
}

static int if_destroy(int fd, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    return ioctl(fd, SIOCIFDESTROY, &ifr);
}

static int if_set_up(int fd, const char *name) {
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, name, sizeof(ifr.ifr_name));
    if (ioctl(fd, SIOCGIFFLAGS, &ifr) < 0) return -1;
    ifr.ifr_flags |= IFF_UP;
    return ioctl(fd, SIOCSIFFLAGS, &ifr);
}

static int if_set_peer(int fd, const char *src, const char *peer) {
    struct if_fake_request ffr;
    memset(&ffr, 0, sizeof(ffr));
    strlcpy(ffr.iffr_u.iffru_peer_name, peer, sizeof(ffr.iffr_u.iffru_peer_name));

    struct ifdrv ifd;
    memset(&ifd, 0, sizeof(ifd));
    strlcpy(ifd.ifd_name, src, sizeof(ifd.ifd_name));
    ifd.ifd_cmd = IF_FAKE_S_CMD_SET_PEER;
    ifd.ifd_len = sizeof(ffr);
    ifd.ifd_data = &ffr;
    return ioctl(fd, SIOCSDRVSPEC, &ifd);
}

static int if_is_active(int fd, const char *name) {
    struct ifmediareq ifm;
    memset(&ifm, 0, sizeof(ifm));
    strlcpy(ifm.ifm_name, name, sizeof(ifm.ifm_name));
    if (ioctl(fd, SIOCGIFMEDIA, &ifm) < 0) return -1;
    return ((ifm.ifm_status & IFM_AVALID) && (ifm.ifm_status & IFM_ACTIVE)) ? 1 : 0;
}

int main(void) {
    const char *a = "feth10", *b = "feth11";
    printf("sizeof(struct if_fake_request) = %zu (0x%zx)\n",
           sizeof(struct if_fake_request), sizeof(struct if_fake_request));

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) {
        perror("socket");
        return 1;
    }

    int rc = 1;
    if (if_create(fd, a) < 0) { perror("SIOCIFCREATE feth10"); goto cleanup; }
    if (if_create(fd, b) < 0) { perror("SIOCIFCREATE feth11"); goto cleanup; }
    printf("[OK] Created %s and %s\n", a, b);

    if (if_set_peer(fd, a, b) < 0) {
        perror("SIOCSDRVSPEC IF_FAKE_S_CMD_SET_PEER (160B)");
        goto cleanup;
    }
    printf("[OK] SIOCSDRVSPEC peer bind %s <-> %s succeeded\n", a, b);

    if (if_set_up(fd, a) < 0 || if_set_up(fd, b) < 0) {
        perror("SIOCSIFFLAGS IFF_UP");
        goto cleanup;
    }
    printf("[OK] Both interfaces set IFF_UP\n");
    printf("[INFO] %s IFM_ACTIVE=%d, %s IFM_ACTIVE=%d\n",
           a, if_is_active(fd, a), b, if_is_active(fd, b));

    printf("\n--- ifconfig %s ---\n", a);
    fflush(stdout);
    (void)system("ifconfig feth10");
    printf("--- ifconfig %s ---\n", b);
    fflush(stdout);
    (void)system("ifconfig feth11");
    rc = 0;

cleanup:
    if (if_nametoindex(a) != 0 && if_destroy(fd, a) < 0) perror("SIOCIFDESTROY feth10");
    if (if_nametoindex(b) != 0 && if_destroy(fd, b) < 0) perror("SIOCIFDESTROY feth11");
    printf("[INFO] After destroy: if_nametoindex(%s)=%u, if_nametoindex(%s)=%u\n",
           a, if_nametoindex(a), b, if_nametoindex(b));
    close(fd);
    return rc;
}
