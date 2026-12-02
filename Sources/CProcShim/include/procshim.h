#ifndef PROCSHIM_H
#define PROCSHIM_H

#include <sys/types.h>
#include <stdint.h>

#define PS_PATH_MAX 4096
#define PS_NAME_MAX 64
#define PS_ADDR_MAX 46

/* Snapshot of one process: ownership, start time, executable and working directory. */
typedef struct {
    pid_t    pid;
    uint32_t uid;
    uint32_t ppid;
    uint64_t start_time;          /* wall-clock start, seconds since epoch */
    char     name[PS_NAME_MAX];   /* pbi_name, or pbi_comm when that is empty */
    char     exe[PS_PATH_MAX];    /* full executable path, empty if unreadable */
    char     cwd[PS_PATH_MAX];    /* working directory, empty if unreadable */
} ps_proc_t;

/* One TCP socket in LISTEN state, with the address it is bound to. */
typedef struct {
    pid_t    pid;
    uint16_t port;
    uint8_t  family;             /* 4 or 6 */
    char     address[PS_ADDR_MAX];
} ps_listener_t;

/* Fills buffer with up to max_count processes. Returns how many were written. */
int ps_list_processes(ps_proc_t *buffer, int max_count);

/* Fills buffer with up to max_count listening TCP sockets. Returns count written. */
int ps_list_listeners(ps_listener_t *buffer, int max_count);

/* Resident footprint in bytes (what Activity Monitor calls "Memory").
   Returns 0 on success, -1 when the process cannot be inspected. */
int ps_proc_footprint(pid_t pid, uint64_t *bytes);

/* Cumulative CPU time and current footprint in one syscall.
   Returns 0 on success, -1 when the process cannot be inspected. */
int ps_proc_usage(pid_t pid, uint64_t *user_ns, uint64_t *system_ns, uint64_t *footprint);

/* 1 when the pid is a live (not exited, not zombie) process, else 0. */
int ps_proc_exists(pid_t pid);

#endif /* PROCSHIM_H */
