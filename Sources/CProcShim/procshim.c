#include "procshim.h"

#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/proc.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <signal.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>

/* proc_listallpids wants a byte count, but reports a pid count when handed
   a buffer. Ask once for the count, then over-allocate for process churn. */
static int ps_all_pids(pid_t **out) {
    *out = NULL;
    int guess = proc_listallpids(NULL, 0);
    if (guess <= 0) return 0;

    size_t capacity = (size_t)guess + 64;
    pid_t *pids = calloc(capacity, sizeof(pid_t));
    if (!pids) return 0;

    int got = proc_listallpids(pids, (int)(capacity * sizeof(pid_t)));
    if (got <= 0) {
        free(pids);
        return 0;
    }
    *out = pids;
    return got;
}

static void ps_copy(char *dst, size_t dstlen, const char *src) {
    if (!src) { dst[0] = '\0'; return; }
    strlcpy(dst, src, dstlen);
}

int ps_list_processes(ps_proc_t *buffer, int max_count) {
    if (!buffer || max_count <= 0) return 0;

    pid_t *pids = NULL;
    int pid_count = ps_all_pids(&pids);
    int written = 0;

    for (int i = 0; i < pid_count && written < max_count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;

        struct proc_bsdinfo bsd;
        memset(&bsd, 0, sizeof(bsd));
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != (int)sizeof(bsd)) {
            continue;
        }

        ps_proc_t *out = &buffer[written];
        memset(out, 0, sizeof(*out));
        out->pid = pid;
        out->uid = bsd.pbi_uid;
        out->ppid = bsd.pbi_ppid;
        out->start_time = bsd.pbi_start_tvsec;
        ps_copy(out->name, sizeof(out->name),
                bsd.pbi_name[0] != '\0' ? bsd.pbi_name : bsd.pbi_comm);

        char path[PROC_PIDPATHINFO_MAXSIZE];
        memset(path, 0, sizeof(path));
        if (proc_pidpath(pid, path, sizeof(path)) > 0) {
            ps_copy(out->exe, sizeof(out->exe), path);
        }

        /* Working directory is the piece lsof cannot give us cleanly, and it is
           what lets a socket be attributed to a project folder. Fails for other
           users' processes, which is why the cwd is allowed to stay empty. */
        struct proc_vnodepathinfo vpi;
        memset(&vpi, 0, sizeof(vpi));
        if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vpi, sizeof(vpi)) == (int)sizeof(vpi)) {
            ps_copy(out->cwd, sizeof(out->cwd), vpi.pvi_cdir.vip_path);
        }

        written++;
    }

    free(pids);
    return written;
}

int ps_list_listeners(ps_listener_t *buffer, int max_count) {
    if (!buffer || max_count <= 0) return 0;

    pid_t *pids = NULL;
    int pid_count = ps_all_pids(&pids);
    int written = 0;

    for (int i = 0; i < pid_count && written < max_count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;

        int fd_estimate = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (fd_estimate <= 0) continue;

        size_t bytes = ((size_t)fd_estimate + 16) * sizeof(struct proc_fdinfo);
        struct proc_fdinfo *fds = malloc(bytes);
        if (!fds) continue;

        int got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, (int)bytes);
        if (got > 0) {
            int fd_count = got / (int)sizeof(struct proc_fdinfo);

            for (int j = 0; j < fd_count && written < max_count; j++) {
                if (fds[j].proc_fdtype != PROX_FDTYPE_SOCKET) continue;

                struct socket_fdinfo si;
                memset(&si, 0, sizeof(si));

                /* Note the argument order: proc_pidfdinfo is (pid, fd, flavor, ...).
                   PROC_PIDFDINFO does not exist; the socket flavor is explicit. */
                int size = proc_pidfdinfo(pid, fds[j].proc_fd, PROC_PIDFDSOCKETINFO, &si, sizeof(si));
                if (size < (int)sizeof(struct socket_fdinfo)) continue;

                /* TCP only: a dev server board has no use for UDP sockets. */
                if (si.psi.soi_protocol != IPPROTO_TCP) continue;
                if (si.psi.soi_kind != SOCKINFO_TCP) continue;

                struct tcp_sockinfo *tcp = &si.psi.soi_proto.pri_tcp;
                struct in_sockinfo *local = &tcp->tcpsi_ini;

                /* libproc reports ports in network byte order. Without ntohs a
                   server on 8765 (0x223D) reads back as 15650 (0x3D22). */
                int local_port = (int)ntohs((uint16_t)local->insi_lport);
                int foreign_port = (int)ntohs((uint16_t)local->insi_fport);

                /* A bound listener has no peer. Established outbound connections
                   share this fd table and are excluded by the foreign port check. */
                if (local_port <= 0 || foreign_port != 0) continue;
#ifdef TSI_S_LISTEN
                if (tcp->tcpsi_state != TSI_S_LISTEN) continue;
#endif

                int is_v6 = (local->insi_vflag & INI_IPV6) != 0;

                char text[PS_ADDR_MAX];
                memset(text, 0, sizeof(text));
                if (is_v6) {
                    inet_ntop(AF_INET6, &local->insi_laddr.ina_6, text, sizeof(text));
                } else {
                    inet_ntop(AF_INET, &local->insi_laddr.ina_46.i46a_addr4, text, sizeof(text));
                }

                ps_listener_t *out = &buffer[written];
                memset(out, 0, sizeof(*out));
                out->pid = pid;
                out->port = (uint16_t)local_port;
                out->family = (uint8_t)(is_v6 ? 6 : 4);
                ps_copy(out->address, sizeof(out->address), text);

                written++;
            }
        }

        free(fds);
    }

    free(pids);
    return written;
}

int ps_proc_footprint(pid_t pid, uint64_t *bytes) {
    if (!bytes) return -1;

    struct rusage_info_v4 info;
    memset(&info, 0, sizeof(info));
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) {
        return -1;
    }

    *bytes = info.ri_phys_footprint;
    return 0;
}

int ps_proc_usage(pid_t pid, uint64_t *user_ns, uint64_t *system_ns, uint64_t *footprint) {
    if (!user_ns || !system_ns || !footprint) return -1;

    struct rusage_info_v4 info;
    memset(&info, 0, sizeof(info));
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) {
        return -1;
    }

    /* Both counters are cumulative nanoseconds, so a caller turns them into a
       percentage by differencing two samples against the wall clock. */
    *user_ns = info.ri_user_time;
    *system_ns = info.ri_system_time;
    *footprint = info.ri_phys_footprint;
    return 0;
}

int ps_proc_exists(pid_t pid) {
    if (pid <= 0) return 0;

    /* kill(pid, 0) succeeds for a zombie, which would make a stopped server look
       like it survived SIGKILL. Ask the kernel for the process status instead. */
    struct proc_bsdinfo bsd;
    memset(&bsd, 0, sizeof(bsd));
    int size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd));

    if (size == (int)sizeof(bsd)) {
        return bsd.pbi_status == SZOMB ? 0 : 1;
    }

    /* On macOS an exited-but-unreaped process reports a zero-length status.
       It still answers kill(pid, 0), so that check alone is not enough. */
    if (size == 0) return 0;

    /* Inspection failed, usually for another user's process. Fall back to
       asking whether the pid is signalable at all. */
    if (kill(pid, 0) == 0) return 1;
    return errno == EPERM ? 1 : 0;
}
