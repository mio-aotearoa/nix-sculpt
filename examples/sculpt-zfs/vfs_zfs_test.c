/*
 * vfs_zfs_test.c — Pure POSIX test exercising Genode's `vfs_zfs.lib.so` plugin.
 *
 * Links ZERO OpenZFS libraries (only Genode libc + posix + ld.lib.so).
 * All file & directory operations on `/zfs/...` are routed transparently by
 * Genode's VFS layer into `vfs_zfs.lib.so` -> OpenZFS 2.4.5 libzpool.
 */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int write_all(const char *path, const char *data) {
    int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        fprintf(stderr, "FAIL: open('%s', O_CREAT) -> %s\n", path, strerror(errno));
        return -1;
    }
    size_t len = strlen(data);
    ssize_t n = write(fd, data, len);
    if (n != (ssize_t)len) {
        fprintf(stderr, "FAIL: write('%s') -> %zd (%s)\n", path, n, strerror(errno));
        close(fd);
        return -1;
    }
    fsync(fd);
    close(fd);
    return 0;
}

static int read_all(const char *path, char *buf, size_t cap) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        fprintf(stderr, "FAIL: open('%s', O_RDONLY) -> %s\n", path, strerror(errno));
        return -1;
    }
    ssize_t n = read(fd, buf, cap - 1);
    close(fd);
    if (n < 0) {
        fprintf(stderr, "FAIL: read('%s') -> %s\n", path, strerror(errno));
        return -1;
    }
    buf[n] = '\0';
    return 0;
}

int main(void) {
    printf("=== [VFS-ZFS 1/4] Creating nested directories via POSIX mkdir() on /zfs ===\n");
    if (mkdir("/zfs/etc", 0755) != 0) {
        fprintf(stderr, "FAIL: mkdir('/zfs/etc') -> %s\n", strerror(errno));
        return 1;
    }
    if (mkdir("/zfs/etc/sculpt", 0755) != 0) {
        fprintf(stderr, "FAIL: mkdir('/zfs/etc/sculpt') -> %s\n", strerror(errno));
        return 1;
    }

    printf("=== [VFS-ZFS 2/4] Writing files via POSIX open()/write()/fsync() into OpenZFS ===\n");
    const char *msg = "Hello from pure POSIX app into OpenZFS 2.4.5 via vfs_zfs.lib.so!\n";
    const char *hid = "deploy | info: stored transparently via Genode vfs_zfs.lib.so\n-\n";
    if (write_all("/zfs/greeting.txt", msg) != 0) return 1;
    if (write_all("/zfs/etc/sculpt/deploy.hid", hid) != 0) return 1;

    struct stat st;
    if (stat("/zfs/greeting.txt", &st) != 0 || (size_t)st.st_size != strlen(msg)) {
        fprintf(stderr, "FAIL: stat('/zfs/greeting.txt') size=%lld expected=%zu\n",
                (long long)st.st_size, strlen(msg));
        return 1;
    }

    printf("=== [VFS-ZFS 3/4] Listing directory via POSIX opendir()/readdir() on /zfs ===\n");
    DIR *d = opendir("/zfs");
    if (!d) {
        fprintf(stderr, "FAIL: opendir('/zfs') -> %s\n", strerror(errno));
        return 1;
    }
    struct dirent *de;
    int seen_etc = 0, seen_greeting = 0;
    while ((de = readdir(d)) != NULL) {
        printf("  /zfs/%s\n", de->d_name);
        if (strcmp(de->d_name, "etc") == 0) seen_etc = 1;
        if (strcmp(de->d_name, "greeting.txt") == 0) seen_greeting = 1;
    }
    closedir(d);
    if (!seen_etc || !seen_greeting) {
        fprintf(stderr, "FAIL: missing directory entries (etc=%d greeting=%d)\n", seen_etc, seen_greeting);
        return 1;
    }

    printf("=== [VFS-ZFS 4/4] Testing POSIX rename(), unlink(), and readback on /zfs ===\n");
    if (rename("/zfs/greeting.txt", "/zfs/renamed.txt") != 0) {
        fprintf(stderr, "FAIL: rename -> %s\n", strerror(errno));
        return 1;
    }
    if (unlink("/zfs/etc/sculpt/deploy.hid") != 0) {
        fprintf(stderr, "FAIL: unlink -> %s\n", strerror(errno));
        return 1;
    }

    char buf[256];
    if (read_all("/zfs/renamed.txt", buf, sizeof(buf)) != 0) return 1;
    printf("READ /zfs/renamed.txt: %s", buf);
    if (strcmp(buf, msg) != 0) {
        fprintf(stderr, "FAIL: content mismatch in /zfs/renamed.txt\n");
        return 1;
    }

    printf("=== SCULPT_VFS_ZFS_PLUGIN_PASSED ===\n");
    return 0;
}
