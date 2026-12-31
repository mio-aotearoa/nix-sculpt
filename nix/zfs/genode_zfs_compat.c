/*
 * Genode / Sculpt OS compatibility layer for OpenZFS 2.4.5 userland (libzpool).
 *
 * Newly authored Genode platform glue (zero duplicated upstream OpenZFS files):
 *   - Portable RFC 4506 memory XDR encoder/decoder for libnvpair (Genode libc
 *     exposes <rpc/xdr.h> declarations without SunRPC XDR implementation).
 *   - Lightweight Genode SPL & zutil OS shims (hostid, zone, mnttab, libzutil
 *     device-discovery hooks) avoiding FreeBSD libgeom / Linux libudev.
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <rpc/types.h>
#include <rpc/xdr.h>
#include <libnvpair.h>
#include <sys/mnttab.h>

/* ---- Portable RFC 4506 XDR memory stream ---- */

static inline uint32_t bswap32_u(uint32_t v) {
    return ((v & 0x000000ffU) << 24) |
           ((v & 0x0000ff00U) << 8)  |
           ((v & 0x00ff0000U) >> 8)  |
           ((v & 0xff000000U) >> 24);
}

static bool_t genode_xdrmem_getlong(XDR *xdrs, long *lp) {
    if (xdrs->x_handy < 4)
        return FALSE;
    uint32_t tmp;
    memcpy(&tmp, xdrs->x_private, 4);
    xdrs->x_private = (char *)xdrs->x_private + 4;
    xdrs->x_handy -= 4;
    *lp = (long)(int32_t)bswap32_u(tmp);
    return TRUE;
}

static bool_t genode_xdrmem_putlong(XDR *xdrs, const long *lp) {
    if (xdrs->x_handy < 4)
        return FALSE;
    uint32_t tmp = bswap32_u((uint32_t)(*lp));
    memcpy(xdrs->x_private, &tmp, 4);
    xdrs->x_private = (char *)xdrs->x_private + 4;
    xdrs->x_handy -= 4;
    return TRUE;
}

static bool_t genode_xdrmem_getbytes(XDR *xdrs, char *addr, unsigned int len) {
    if ((unsigned int)xdrs->x_handy < len)
        return FALSE;
    if (len > 0)
        memcpy(addr, xdrs->x_private, len);
    xdrs->x_private = (char *)xdrs->x_private + len;
    xdrs->x_handy -= len;
    return TRUE;
}

static bool_t genode_xdrmem_putbytes(XDR *xdrs, const char *addr, unsigned int len) {
    if ((unsigned int)xdrs->x_handy < len)
        return FALSE;
    if (len > 0)
        memcpy(xdrs->x_private, addr, len);
    xdrs->x_private = (char *)xdrs->x_private + len;
    xdrs->x_handy -= len;
    return TRUE;
}

static unsigned int genode_xdrmem_getpostn(XDR *xdrs) {
    return (unsigned int)((char *)xdrs->x_private - (char *)xdrs->x_base);
}

static bool_t genode_xdrmem_setpostn(XDR *xdrs, unsigned int pos) {
    char *newaddr = (char *)xdrs->x_base + pos;
    char *lastaddr = (char *)xdrs->x_private + xdrs->x_handy;
    if (newaddr > lastaddr || newaddr < (char *)xdrs->x_base)
        return FALSE;
    xdrs->x_private = newaddr;
    xdrs->x_handy = (unsigned int)(lastaddr - newaddr);
    return TRUE;
}

static int32_t *genode_xdrmem_inline(XDR *xdrs, unsigned int len) {
    if ((unsigned int)xdrs->x_handy < len)
        return NULL;
    int32_t *buf = (int32_t *)xdrs->x_private;
    xdrs->x_private = (char *)xdrs->x_private + len;
    xdrs->x_handy -= len;
    return buf;
}

static void genode_xdrmem_destroy(XDR *xdrs) {
    (void)xdrs;
}

static bool_t genode_xdrmem_control(XDR *xdrs, int req, void *info) {
    (void)xdrs; (void)req; (void)info;
    return FALSE;
}

static struct xdr_ops genode_xdrmem_ops = {
    .x_getlong  = genode_xdrmem_getlong,
    .x_putlong  = genode_xdrmem_putlong,
    .x_getbytes = genode_xdrmem_getbytes,
    .x_putbytes = genode_xdrmem_putbytes,
    .x_getpostn = genode_xdrmem_getpostn,
    .x_setpostn = genode_xdrmem_setpostn,
    .x_inline   = genode_xdrmem_inline,
    .x_destroy  = genode_xdrmem_destroy,
    .x_control  = genode_xdrmem_control,
};

void xdrmem_create(XDR *xdrs, char *addr, unsigned int size, enum xdr_op op) {
    xdrs->x_op = op;
    xdrs->x_ops = &genode_xdrmem_ops;
    xdrs->x_private = addr;
    xdrs->x_base = addr;
    xdrs->x_handy = size;
}

bool_t xdr_int(XDR *xdrs, int *ip) {
    long l;
    if (xdrs->x_op == XDR_ENCODE) {
        l = (long)*ip;
        return XDR_PUTLONG(xdrs, &l);
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (!XDR_GETLONG(xdrs, &l)) return FALSE;
        *ip = (int)l;
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_u_int(XDR *xdrs, unsigned int *up) {
    long l;
    if (xdrs->x_op == XDR_ENCODE) {
        l = (long)(uint32_t)*up;
        return XDR_PUTLONG(xdrs, &l);
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (!XDR_GETLONG(xdrs, &l)) return FALSE;
        *up = (unsigned int)(uint32_t)l;
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_short(XDR *xdrs, short *sp) {
    long l;
    if (xdrs->x_op == XDR_ENCODE) {
        l = (long)*sp;
        return XDR_PUTLONG(xdrs, &l);
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (!XDR_GETLONG(xdrs, &l)) return FALSE;
        *sp = (short)l;
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_u_short(XDR *xdrs, unsigned short *usp) {
    long l;
    if (xdrs->x_op == XDR_ENCODE) {
        l = (long)*usp;
        return XDR_PUTLONG(xdrs, &l);
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (!XDR_GETLONG(xdrs, &l)) return FALSE;
        *usp = (unsigned short)l;
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_char(XDR *xdrs, char *cp) {
    int i = (int)(signed char)*cp;
    if (!xdr_int(xdrs, &i)) return FALSE;
    *cp = (char)i;
    return TRUE;
}

bool_t xdr_u_char(XDR *xdrs, unsigned char *cp) {
    unsigned int u = *cp;
    if (!xdr_u_int(xdrs, &u)) return FALSE;
    *cp = (unsigned char)u;
    return TRUE;
}

bool_t xdr_int8_t(XDR *xdrs, int8_t *ip) {
    int i = *ip;
    if (!xdr_int(xdrs, &i)) return FALSE;
    *ip = (int8_t)i;
    return TRUE;
}

bool_t xdr_uint8_t(XDR *xdrs, uint8_t *up) {
    unsigned int u = *up;
    if (!xdr_u_int(xdrs, &u)) return FALSE;
    *up = (uint8_t)u;
    return TRUE;
}

bool_t xdr_int16_t(XDR *xdrs, int16_t *ip) {
    short s = *ip;
    if (!xdr_short(xdrs, &s)) return FALSE;
    *ip = s;
    return TRUE;
}

bool_t xdr_uint16_t(XDR *xdrs, uint16_t *up) {
    unsigned short u = *up;
    if (!xdr_u_short(xdrs, &u)) return FALSE;
    *up = u;
    return TRUE;
}

bool_t xdr_int32_t(XDR *xdrs, int32_t *ip) {
    int i = *ip;
    if (!xdr_int(xdrs, &i)) return FALSE;
    *ip = i;
    return TRUE;
}

bool_t xdr_uint32_t(XDR *xdrs, uint32_t *up) {
    unsigned int u = *up;
    if (!xdr_u_int(xdrs, &u)) return FALSE;
    *up = u;
    return TRUE;
}

bool_t xdr_longlong_t(XDR *xdrs, quad_t *llp) {
    if (xdrs->x_op == XDR_ENCODE) {
        uint64_t v = (uint64_t)*llp;
        uint32_t hi = (uint32_t)(v >> 32);
        uint32_t lo = (uint32_t)(v & 0xffffffffULL);
        return xdr_u_int(xdrs, &hi) && xdr_u_int(xdrs, &lo);
    }
    if (xdrs->x_op == XDR_DECODE) {
        uint32_t hi = 0, lo = 0;
        if (!xdr_u_int(xdrs, &hi) || !xdr_u_int(xdrs, &lo)) return FALSE;
        *llp = (quad_t)(((uint64_t)hi << 32) | (uint64_t)lo);
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_u_longlong_t(XDR *xdrs, u_quad_t *ullp) {
    quad_t q = (quad_t)*ullp;
    if (!xdr_longlong_t(xdrs, &q)) return FALSE;
    *ullp = (u_quad_t)q;
    return TRUE;
}

bool_t xdr_int64_t(XDR *xdrs, int64_t *ip) {
    quad_t q = *ip;
    if (!xdr_longlong_t(xdrs, &q)) return FALSE;
    *ip = q;
    return TRUE;
}

bool_t xdr_uint64_t(XDR *xdrs, uint64_t *up) {
    u_quad_t q = *up;
    if (!xdr_u_longlong_t(xdrs, &q)) return FALSE;
    *up = q;
    return TRUE;
}

bool_t xdr_double(XDR *xdrs, double *dp) {
    uint64_t bits = 0;
    if (xdrs->x_op == XDR_ENCODE) {
        memcpy(&bits, dp, sizeof(bits));
        return xdr_uint64_t(xdrs, &bits);
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (!xdr_uint64_t(xdrs, &bits)) return FALSE;
        memcpy(dp, &bits, sizeof(*dp));
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_opaque(XDR *xdrs, char *cp, unsigned int cnt) {
    static const char zeros[4] = {0, 0, 0, 0};
    char crud[4];
    unsigned int rndup = cnt % 4;
    if (rndup > 0) rndup = 4 - rndup;

    if (xdrs->x_op == XDR_DECODE) {
        if (!XDR_GETBYTES(xdrs, cp, cnt)) return FALSE;
        if (rndup > 0 && !XDR_GETBYTES(xdrs, crud, rndup)) return FALSE;
        return TRUE;
    }
    if (xdrs->x_op == XDR_ENCODE) {
        if (!XDR_PUTBYTES(xdrs, cp, cnt)) return FALSE;
        if (rndup > 0 && !XDR_PUTBYTES(xdrs, zeros, rndup)) return FALSE;
        return TRUE;
    }
    return xdrs->x_op == XDR_FREE ? TRUE : FALSE;
}

bool_t xdr_bytes(XDR *xdrs, char **cpp, unsigned int *sizep, unsigned int maxsize) {
    unsigned int nodesize = *sizep;
    if (!xdr_u_int(xdrs, &nodesize)) return FALSE;
    if (nodesize > maxsize && xdrs->x_op != XDR_FREE) return FALSE;
    *sizep = nodesize;
    if (xdrs->x_op == XDR_FREE) {
        free(*cpp);
        *cpp = NULL;
        return TRUE;
    }
    if (xdrs->x_op == XDR_DECODE && *cpp == NULL) {
        *cpp = (char *)malloc(nodesize ? nodesize : 1);
        if (*cpp == NULL) return FALSE;
    }
    return xdr_opaque(xdrs, *cpp, nodesize);
}

bool_t xdr_string(XDR *xdrs, char **cpp, unsigned int maxsize) {
    unsigned int size = 0;
    if (xdrs->x_op == XDR_ENCODE) {
        if (*cpp == NULL) return FALSE;
        size = (unsigned int)strlen(*cpp);
    }
    if (!xdr_u_int(xdrs, &size)) return FALSE;
    if (size > maxsize && xdrs->x_op != XDR_FREE) return FALSE;
    if (xdrs->x_op == XDR_FREE) {
        free(*cpp);
        *cpp = NULL;
        return TRUE;
    }
    if (xdrs->x_op == XDR_DECODE) {
        if (*cpp == NULL) {
            *cpp = (char *)malloc(size + 1);
            if (*cpp == NULL) return FALSE;
        }
        if (!xdr_opaque(xdrs, *cpp, size)) return FALSE;
        (*cpp)[size] = '\0';
        return TRUE;
    }
    return xdr_opaque(xdrs, *cpp, size);
}

bool_t xdr_array(XDR *xdrs, char **addrp, unsigned int *sizep,
                 unsigned int maxsize, unsigned int elsize, xdrproc_t elproc) {
    unsigned int c = *sizep;
    if (!xdr_u_int(xdrs, &c)) return FALSE;
    if (c > maxsize && xdrs->x_op != XDR_FREE) return FALSE;
    *sizep = c;
    if (c == 0) return TRUE;
    if (xdrs->x_op == XDR_DECODE && *addrp == NULL) {
        *addrp = (char *)calloc(c, elsize);
        if (*addrp == NULL) return FALSE;
    }
    char *target = *addrp;
    for (unsigned int i = 0; i < c; i++) {
        if (!(*elproc)(xdrs, target)) return FALSE;
        target += elsize;
    }
    if (xdrs->x_op == XDR_FREE) {
        free(*addrp);
        *addrp = NULL;
    }
    return TRUE;
}

bool_t xdr_vector(XDR *xdrs, char *basep, unsigned int nelem,
                  unsigned int elemsize, xdrproc_t xdr_elem) {
    char *elptr = basep;
    for (unsigned int i = 0; i < nelem; i++) {
        if (!(*xdr_elem)(xdrs, elptr)) return FALSE;
        elptr += elemsize;
    }
    return TRUE;
}

/* ---- Lightweight Genode SPL & zutil OS shims ---- */

uint32_t get_system_hostid(void) {
    return 0x5c019701U; /* "sculpt01" deterministic hostid */
}

const char *getexecname(void) {
    return "zfs_sculpt";
}

unsigned int getzoneid(void) {
    return 0;
}

int getmntany(FILE *fp, struct mnttab *mgetp, struct mnttab *mrefp) {
    (void)fp; (void)mgetp; (void)mrefp;
    return -1;
}

int getextmntent(const char *path, struct extmnttab *entry, struct stat *statbuf) {
    (void)path; (void)entry; (void)statbuf;
    return -1;
}

int getmntent(FILE *fp, struct mnttab *mp) {
    (void)fp; (void)mp;
    return -1;
}

const char *zfs_strip_path(const char *path) {
    const char *p = strrchr(path, '/');
    return p ? p + 1 : path;
}

char *zfs_strip_partition(char *path) {
    return path;
}

int zfs_append_partition(char *path, size_t max_len) {
    (void)path; (void)max_len;
    return 0;
}

int zfs_dev_flush(int fd) {
    return fsync(fd);
}

int zfs_dev_is_dm(const char *dev_name) {
    (void)dev_name;
    return 0;
}

int zfs_dev_is_whole_disk(const char *dev_name) {
    (void)dev_name;
    return 0;
}

int zfs_device_get_devid(struct udev_device *dev, char *buf, size_t buflen) {
    (void)dev; (void)buf; (void)buflen;
    return ENODATA;
}

int zfs_device_get_physical(struct udev_device *dev, char *buf, size_t buflen) {
    (void)dev; (void)buf; (void)buflen;
    return ENODATA;
}

void update_vdev_config_dev_strs(nvlist_t *nv) {
    (void)nv;
}

void update_vdevs_config_dev_sysfs_path(nvlist_t *config) {
    (void)config;
}

void zpool_open_func(void *arg) {
    (void)arg;
}

int zfs_get_enclosure_sysfs_path(const char *dev_name, char *buf, size_t buflen) {
    (void)dev_name; (void)buf; (void)buflen;
    return ENOENT;
}

int zpool_find_import_blkid(void *hdl, void *args, void *ret) {
    (void)hdl; (void)args; (void)ret;
    return 0;
}

const char *const *zpool_default_search_paths(size_t *count) {
    static const char *const paths[] = { "/dev", "/tmp", "/zfs" };
    *count = 3;
    return paths;
}

void libzutil_init_os(void) {}
void libzutil_fini_os(void) {}

/* POSIX / Genode compat shims for libzpool */
int mlockall(int flags) {
    (void)flags;
    return 0;
}

int munlockall(void) {
    return 0;
}

int chmod(const char *p, mode_t m) {
    (void)p; (void)m;
    return 0;
}

int fchmod(int fd, mode_t m) {
    (void)fd; (void)m;
    return 0;
}

int mprotect(void *addr, size_t len, int prot) {
    (void)addr; (void)len; (void)prot;
    return 0;
}

int flock(int fd, int op) {
    (void)fd; (void)op;
    return 0;
}

int sched_yield(void) {
    return 0;
}

int pthread_attr_setinheritsched(pthread_attr_t *attr, int inherit) {
    (void)attr; (void)inherit;
    return 0;
}

int pthread_attr_setstack(pthread_attr_t *attr, void *stackaddr, size_t stacksize) {
    (void)attr; (void)stackaddr; (void)stacksize;
    return 0;
}

int pthread_getname_np(pthread_t thread, char *name, size_t len) {
    (void)thread;
    if (name && len > 0)
        snprintf(name, len, "zfs");
    return 0;
}

int pthread_setname_np(pthread_t thread, const char *name) {
    (void)thread; (void)name;
    return 0;
}

int pthread_getthreadid_np(void) {
    return (int)(uintptr_t)pthread_self();
}

/* ---- Deadlock-free Genode memory-dataspace vdev table (`mem://...`) ----
 * Allows `vfs_zfs.lib.so` to serve OpenZFS I/O on a Genode `Attached_ram_dataspace`
 * without re-entering Libc's global VFS mutex from ZFS background zio/txg threads.
 */
#define GENODE_MEMVDEV_MAX 8
#define GENODE_MEMVDEV_FD_BASE (-1000)

typedef struct {
    char name[128];
    uint8_t *base;
    uint64_t size;
    int in_use;
} genode_memvdev_t;

static genode_memvdev_t g_memvdevs[GENODE_MEMVDEV_MAX];

int genode_memvdev_register(const char *path, void *base, uint64_t size) {
    for (int i = 0; i < GENODE_MEMVDEV_MAX; i++) {
        if (g_memvdevs[i].in_use && strcmp(g_memvdevs[i].name, path) == 0) {
            g_memvdevs[i].base = (uint8_t *)base;
            g_memvdevs[i].size = size;
            return 0;
        }
    }
    for (int i = 0; i < GENODE_MEMVDEV_MAX; i++) {
        if (!g_memvdevs[i].in_use) {
            snprintf(g_memvdevs[i].name, sizeof(g_memvdevs[i].name), "%s", path);
            g_memvdevs[i].base = (uint8_t *)base;
            g_memvdevs[i].size = size;
            g_memvdevs[i].in_use = 1;
            return 0;
        }
    }
    return -1;
}

int genode_memvdev_open(const char *path) {
    for (int i = 0; i < GENODE_MEMVDEV_MAX; i++) {
        if (g_memvdevs[i].in_use && strcmp(g_memvdevs[i].name, path) == 0)
            return GENODE_MEMVDEV_FD_BASE - i;
    }
    return -1;
}

int genode_memvdev_is_fd(int fd) {
    int idx = GENODE_MEMVDEV_FD_BASE - fd;
    return (idx >= 0 && idx < GENODE_MEMVDEV_MAX && g_memvdevs[idx].in_use) ? 1 : 0;
}

ssize_t genode_memvdev_pread(int fd, void *buf, size_t count, off_t off) {
    int idx = GENODE_MEMVDEV_FD_BASE - fd;
    if (idx < 0 || idx >= GENODE_MEMVDEV_MAX || !g_memvdevs[idx].in_use || off < 0) {
        errno = EINVAL;
        return -1;
    }
    uint64_t uoff = (uint64_t)off;
    if (uoff >= g_memvdevs[idx].size)
        return 0;
    uint64_t avail = g_memvdevs[idx].size - uoff;
    size_t n = (avail < (uint64_t)count) ? (size_t)avail : count;
    memcpy(buf, g_memvdevs[idx].base + uoff, n);
    return (ssize_t)n;
}

ssize_t genode_memvdev_pwrite(int fd, const void *buf, size_t count, off_t off) {
    int idx = GENODE_MEMVDEV_FD_BASE - fd;
    if (idx < 0 || idx >= GENODE_MEMVDEV_MAX || !g_memvdevs[idx].in_use || off < 0) {
        errno = EINVAL;
        return -1;
    }
    uint64_t uoff = (uint64_t)off;
    if (uoff >= g_memvdevs[idx].size) {
        errno = ENOSPC;
        return -1;
    }
    uint64_t avail = g_memvdevs[idx].size - uoff;
    size_t n = (avail < (uint64_t)count) ? (size_t)avail : count;
    memcpy(g_memvdevs[idx].base + uoff, buf, n);
    return (ssize_t)n;
}

int genode_memvdev_getattr(int fd, uint64_t *size_out) {
    int idx = GENODE_MEMVDEV_FD_BASE - fd;
    if (idx < 0 || idx >= GENODE_MEMVDEV_MAX || !g_memvdevs[idx].in_use)
        return -1;
    *size_out = g_memvdevs[idx].size;
    return 0;
}

int genode_memvdev_active(void) {
    for (int i = 0; i < GENODE_MEMVDEV_MAX; i++) {
        if (g_memvdevs[i].in_use)
            return 1;
    }
    return 0;
}

void genode_prng_fill(uint8_t *ptr, size_t len) {
    static uint64_t state = 0;
    if (state == 0) {
        uint32_t lo = 0, hi = 0;
        __asm__ volatile("rdtsc" : "=a"(lo), "=d"(hi));
        state = (((uint64_t)hi << 32) | lo) ^ 0x9e3779b97f4a7c15ULL;
        if (state == 0)
            state = 0x5c019701deadbeefULL;
    }
    for (size_t i = 0; i < len; i++) {
        state ^= state >> 12;
        state ^= state << 25;
        state ^= state >> 27;
        ptr[i] = (uint8_t)((state * 0x2545f4914f6cdd1dULL) >> 56);
    }
}
