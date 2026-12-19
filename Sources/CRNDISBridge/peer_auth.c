#ifndef __APPLE_API_UNSTABLE
#define __APPLE_API_UNSTABLE 1
#endif

#include "rndis_internal.h"

#include <CoreFoundation/CoreFoundation.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <errno.h>
#include <grp.h>
#include <launch.h>
#include <membership.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/ucred.h>
#include <sys/un.h>
#include <unistd.h>

static gid_t resolve_admin_gid(void) {
    struct group grp;
    struct group *result = NULL;
    char buf[1024];
    if (getgrnam_r("admin", &grp, buf, sizeof(buf), &result) == 0 && result != NULL) {
        return result->gr_gid;
    }
    return (gid_t)80;
}

static int is_user_in_admin_group(uid_t uid) {
    uuid_t user_uuid;
    uuid_t admin_uuid;
    int is_member = 0;

    if (mbr_uid_to_uuid(uid, user_uuid) != 0) {
        return 0;
    }
    if (mbr_gid_to_uuid(resolve_admin_gid(), admin_uuid) != 0) {
        return 0;
    }
    if (mbr_check_membership(user_uuid, admin_uuid, &is_member) != 0) {
        return 0;
    }
    return is_member != 0;
}

int verify_peer_credentials(int client_fd, uint32_t *out_uid) {
    if (client_fd < 0) {
        return RNDIS_ERR_INVALID_ARG;
    }

    struct xucred cred;
    memset(&cred, 0, sizeof(cred));
    socklen_t len = sizeof(cred);

    /* MUST use SOL_LOCAL (0), NEVER SOL_SOCKET (which maps to SO_DEBUG) */
    int rc = getsockopt(client_fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len);
    if (rc != 0 || len != sizeof(struct xucred) || cred.cr_version != XUCRED_VERSION) {
        return -EPERM;
    }

    uid_t peer_uid = cred.cr_uid;
    if (out_uid) {
        *out_uid = (uint32_t)peer_uid;
    }

    /* Always allow root maintenance scripts */
    if (peer_uid == 0) {
        return RNDIS_OK;
    }

    /* Dynamically query current console user, rejecting NULL and "loginwindow" */
    SCDynamicStoreRef store = SCDynamicStoreCreate(NULL, CFSTR("com.androidusbmac.helper.auth"), NULL, NULL);
    if (!store) {
        return -EACCES;
    }

    uid_t console_uid = 0;
    gid_t console_gid = 0;
    CFStringRef console_user = SCDynamicStoreCopyConsoleUser(store, &console_uid, &console_gid);
    CFRelease(store);

    if (!console_user) {
        return -EACCES;
    }

    int is_loginwindow = (CFStringCompare(console_user, CFSTR("loginwindow"), 0) == kCFCompareEqualTo);
    CFRelease(console_user);

    if (is_loginwindow) {
        return -EACCES;
    }

    if (peer_uid != console_uid) {
        return -EACCES;
    }

    /* Use OpenDirectory membership API to avoid xucred.cr_groups[16] truncation */
    if (!is_user_in_admin_group(peer_uid)) {
        return -EACCES;
    }

    return RNDIS_OK;
}

int ipc_activate_launchd_socket(const char *socket_name, int *out_fd) {
    if (!socket_name || socket_name[0] == '\0' || !out_fd) {
        return RNDIS_ERR_INVALID_ARG;
    }

    int *fds = NULL;
    size_t cnt = 0;
    int err = launch_activate_socket(socket_name, &fds, &cnt);
    if (err != 0) {
        return -err;
    }
    if (!fds || cnt == 0) {
        if (fds) {
            free(fds);
        }
        return RNDIS_ERR_NO_DEVICE;
    }

    *out_fd = fds[0];
    for (size_t i = 1; i < cnt; i++) {
        close(fds[i]);
    }
    free(fds);
    return RNDIS_OK;
}
