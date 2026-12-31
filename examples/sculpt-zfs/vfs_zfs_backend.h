#ifndef SCULPT_VFS_ZFS_BACKEND_H
#define SCULPT_VFS_ZFS_BACKEND_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct zfs_vfs_ctx zfs_vfs_ctx_t;

/* Register a deadlock-free Genode RAM dataspace backing a `mem://...` vdev path. */
int zfs_vfs_register_mem_vdev(const char *vdev_path, void *base, uint64_t size_bytes);

/* Spawn a real libc pthread worker so OpenZFS pthread_self()/cv_wait() work cleanly. */
int zfs_vfs_start_worker(void (*entry)(void *), void *arg);

/*
 * Mount (import existing or create new) an OpenZFS 2.4.5 pool & dataset backed by vdev_path.
 * compression: "zstd", "lz4", or "off" (NULL defaults to "zstd").
 */
zfs_vfs_ctx_t *zfs_vfs_mount(const char *vdev_path,
                             const char *pool_name,
                             const char *dataset_name,
                             uint64_t size_mb,
                             const char *compression,
                             int readonly);

void zfs_vfs_unmount(zfs_vfs_ctx_t *ctx);

/* Stat path relative to mounted dataset root ("/" or "foo/bar"). Returns 0 on success. */
int zfs_vfs_stat(zfs_vfs_ctx_t *ctx, const char *path, int *is_dir_out, uint64_t *size_out);

/* Create directory (returns 0 on created, 1 if already exists, <0 on error). */
int zfs_vfs_mkdir(zfs_vfs_ctx_t *ctx, const char *path);

/* Open existing file or create a new regular file; returns 0 on success with DMU object ID. */
int zfs_vfs_open_file(zfs_vfs_ctx_t *ctx, const char *path, int create, uint64_t *obj_out);

/* Read up to len bytes starting at offset from a DMU file object. */
int zfs_vfs_read(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t offset,
                 void *buf, size_t len, size_t *bytes_read_out);

/* Write len bytes starting at offset to a DMU file object (CoW TXG). */
int zfs_vfs_write(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t offset,
                  const void *buf, size_t len);

/* Resize (truncate or zero-extend) a DMU file object. */
int zfs_vfs_truncate(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t new_size);

/* Wait for all pending CoW transaction groups to sync to the vdev. */
void zfs_vfs_sync(zfs_vfs_ctx_t *ctx);

/* Count entries in directory dir_path. */
unsigned zfs_vfs_num_dirent(zfs_vfs_ctx_t *ctx, const char *dir_path);

/* Read entry at 0-based index in directory dir_path. Returns 0 on entry, 1 on EOF, <0 on error. */
int zfs_vfs_readdir(zfs_vfs_ctx_t *ctx, const char *dir_path, unsigned index,
                    char *name_out, size_t name_cap, int *is_dir_out);

/* Remove file or empty directory. */
int zfs_vfs_unlink(zfs_vfs_ctx_t *ctx, const char *path);

/* Rename file or directory atomically within the dataset. */
int zfs_vfs_rename(zfs_vfs_ctx_t *ctx, const char *from_path, const char *to_path);

#ifdef __cplusplus
}
#endif

#endif /* SCULPT_VFS_ZFS_BACKEND_H */
