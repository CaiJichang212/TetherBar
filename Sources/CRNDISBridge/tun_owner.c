#include "rndis_bridge.h"

#include <ctype.h>
#include <libproc.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/socket.h>

static int parse_utun_unit(const char *if_name, uint32_t *out_sc_unit) {
    if (!if_name || !out_sc_unit) {
        return 0;
    }
    if (strncmp(if_name, "utun", 4) != 0) {
        return 0;
    }
    const char *digits = if_name + 4;
    if (*digits == '\0') {
        return 0;
    }
    for (const char *p = digits; *p != '\0'; p++) {
        if (!isdigit((unsigned char)*p)) {
            return 0;
        }
    }
    char *endptr = NULL;
    unsigned long unit = strtoul(digits, &endptr, 10);
    if (!endptr || *endptr != '\0' || unit >= (unsigned long)UINT32_MAX) {
        return 0;
    }
    /* In XNU if_utun.c, utunN corresponds to kern_ctl sc_unit == N + 1. */
    *out_sc_unit = (uint32_t)(unit + 1ul);
    return 1;
}

int rndis_lookup_utun_owner(
    const char *utun_if,
    int32_t *out_pid,
    char *out_proc_name,
    size_t proc_name_cap,
    char *out_exec_path,
    size_t exec_path_cap
) {
    if (out_pid) {
        *out_pid = 0;
    }
    if (out_proc_name && proc_name_cap > 0) {
        out_proc_name[0] = '\0';
    }
    if (out_exec_path && exec_path_cap > 0) {
        out_exec_path[0] = '\0';
    }

    uint32_t target_unit = 0;
    if (!parse_utun_unit(utun_if, &target_unit)) {
        return RNDIS_ERR_INVALID_ARG;
    }

    int estimated = proc_listallpids(NULL, 0);
    if (estimated <= 0) {
        return RNDIS_ERR_NO_DEVICE;
    }

    size_t pid_cap = (size_t)estimated + 64u;
    pid_t *pids = (pid_t *)calloc(pid_cap, sizeof(pid_t));
    if (!pids) {
        return RNDIS_ERR_NO_DEVICE;
    }

    int pid_count = proc_listallpids(pids, (int)(pid_cap * sizeof(pid_t)));
    if (pid_count <= 0) {
        free(pids);
        return RNDIS_ERR_NO_DEVICE;
    }
    if ((size_t)pid_count > pid_cap) {
        pid_count = (int)pid_cap;
    }

    struct proc_fdinfo *fd_buf = NULL;
    size_t fd_buf_cap = 0;
    int result = RNDIS_ERR_NO_DEVICE;

    for (int i = 0; i < pid_count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) {
            continue;
        }

        int needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (needed <= 0) {
            continue;
        }
        size_t req_bytes = (size_t)needed + 16u * sizeof(struct proc_fdinfo);
        if (req_bytes > fd_buf_cap) {
            struct proc_fdinfo *grown = (struct proc_fdinfo *)realloc(fd_buf, req_bytes);
            if (!grown) {
                continue;
            }
            fd_buf = grown;
            fd_buf_cap = req_bytes;
        }

        int actual = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fd_buf, (int)fd_buf_cap);
        if (actual <= 0) {
            continue;
        }
        size_t num_fds = (size_t)actual / sizeof(struct proc_fdinfo);
        for (size_t j = 0; j < num_fds; j++) {
            if (fd_buf[j].proc_fdtype != PROX_FDTYPE_SOCKET) {
                continue;
            }
            struct socket_fdinfo sinfo;
            memset(&sinfo, 0, sizeof(sinfo));
            int sret = proc_pidfdinfo(
                pid,
                fd_buf[j].proc_fd,
                PROC_PIDFDSOCKETINFO,
                &sinfo,
                (int)sizeof(sinfo)
            );
            if (sret != (int)sizeof(sinfo)) {
                continue;
            }
            if (sinfo.psi.soi_family == AF_SYSTEM &&
                sinfo.psi.soi_kind == SOCKINFO_KERN_CTL &&
                sinfo.psi.soi_proto.pri_kern_ctl.kcsi_unit == target_unit &&
                strcmp(sinfo.psi.soi_proto.pri_kern_ctl.kcsi_name, "com.apple.net.utun_control") == 0) {
                if (out_pid) {
                    *out_pid = (int32_t)pid;
                }
                if (out_proc_name && proc_name_cap > 0) {
                    int nlen = proc_name(pid, out_proc_name, (uint32_t)proc_name_cap);
                    if (nlen <= 0) {
                        out_proc_name[0] = '\0';
                    } else {
                        out_proc_name[proc_name_cap - 1] = '\0';
                    }
                }
                if (out_exec_path && exec_path_cap > 0) {
                    int plen = proc_pidpath(pid, out_exec_path, (uint32_t)exec_path_cap);
                    if (plen <= 0) {
                        out_exec_path[0] = '\0';
                    } else {
                        out_exec_path[exec_path_cap - 1] = '\0';
                    }
                }
                result = RNDIS_OK;
                break;
            }
        }
        if (result == RNDIS_OK) {
            break;
        }
    }

    free(fd_buf);
    free(pids);
    return result;
}
