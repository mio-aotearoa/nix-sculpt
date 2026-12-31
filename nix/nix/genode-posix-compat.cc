#include <cerrno>
#include <cstring>
#include <sys/param.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

extern "C" {

int posix_fallocate(int, off_t, off_t) {
    return ENOTSUP;
}

int posix_openpt(int) {
    errno = ENOSYS;
    return -1;
}

pid_t getpgid(pid_t pid) {
    return pid == 0 ? getpid() : pid;
}

int setpgid(pid_t, pid_t) {
    return 0;
}

pid_t setsid(void) {
    return getpid();
}

int setrlimit(int, const struct rlimit *) {
    return 0;
}

/* Genode enforces permissions via capability routing and VFS policies rather than POSIX mode/uid bits. */
int chmod(const char *, mode_t) {
    return 0;
}

int fchmod(int, mode_t) {
    return 0;
}

int fchmodat(int, const char *, mode_t, int) {
    return 0;
}

int chown(const char *, uid_t, gid_t) {
    return 0;
}

int lchown(const char *, uid_t, gid_t) {
    return 0;
}

int fchown(int, uid_t, gid_t) {
    return 0;
}

int fchownat(int, const char *, uid_t, gid_t, int) {
    return 0;
}

/* Matches Genode libc's fcntl(F_SETLKW) semantics for single-VFS store locking. */
int flock(int, int) {
    return 0;
}

int utimes(const char *, const struct timeval *) {
    return 0;
}

int utimensat(int, const char *, const struct timespec[2], int) {
    return 0;
}

int futimens(int, const struct timespec[2]) {
    return 0;
}

/* Genode libc leaves mprotect unimplemented; Boost.Context asserts mprotect(guard, PROT_NONE) == 0. */
int mprotect(void *, size_t, int) {
    return 0;
}

/* Genode VFS does not expose POSIX statfs/statvfs; report a writable VFS with headroom. */
static void fill_genode_statvfs(struct statvfs *buf) {
    if (!buf)
        return;
    std::memset(buf, 0, sizeof(*buf));
    buf->f_bsize = 4096;
    buf->f_frsize = 4096;
    buf->f_blocks = 1048576;
    buf->f_bfree = 524288;
    buf->f_bavail = 524288;
    buf->f_files = 262144;
    buf->f_ffree = 131072;
    buf->f_favail = 131072;
    buf->f_namemax = 255;
}

int statvfs(const char *, struct statvfs *buf) {
    fill_genode_statvfs(buf);
    return 0;
}

int fstatvfs(int, struct statvfs *buf) {
    fill_genode_statvfs(buf);
    return 0;
}

int statfs(const char *, struct statfs *buf) {
    if (buf) {
        std::memset(buf, 0, sizeof(*buf));
        buf->f_bsize = 4096;
        buf->f_iosize = 4096;
        buf->f_blocks = 1048576;
        buf->f_bfree = 524288;
        buf->f_bavail = 524288;
        buf->f_files = 262144;
        buf->f_ffree = 131072;
        buf->f_namemax = 255;
        std::strcpy(buf->f_fstypename, "genode-vfs");
        std::strcpy(buf->f_mntonname, "/");
    }
    return 0;
}

int fstatfs(int, struct statfs *buf) {
    return statfs("/", buf);
}

int getfsstat(struct statfs *buf, long bufsize, int) {
    if (!buf)
        return 1;
    if (bufsize >= static_cast<long>(sizeof(struct statfs))) {
        statfs("/", buf);
        return 1;
    }
    return 0;
}

unsigned long long ZSTD_trace_compress_begin(const void *) { return 0; }
void ZSTD_trace_compress_end(unsigned long long, const void *) {}

} // extern "C"
