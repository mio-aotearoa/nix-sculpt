/*
 * vfs_zfs_backend.c — Hierarchical POSIX/VFS storage backend on real OpenZFS 2.4.5 libzpool
 *
 * Uses the exact same on-disk DMU + ZAP object format as `zfs_sculpt`:
 *   - Root directory ZAP at fixed DMU object ID 1 (`DMU_OT_DIRECTORY_CONTENTS`)
 *   - Subdirectories stored as ZAP objects (`DMU_OT_DIRECTORY_CONTENTS`)
 *   - Regular files stored as `DMU_OT_PLAIN_FILE_CONTENTS` with an 8-byte exact byte-length
 *     header followed by payload bytes, protected by Fletcher4 checksums + ZSTD/LZ4 + CoW TXGs.
 */

#include "vfs_zfs_backend.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <libnvpair.h>
#include <libzutil.h>
#include <sys/dmu.h>
#include <sys/dmu_objset.h>
#include <sys/dmu_tx.h>
#include <sys/dsl_dataset.h>
#include <sys/dsl_dir.h>
#include <sys/dsl_prop.h>
#include <sys/spa.h>
#include <sys/spa_impl.h>
#include <sys/txg.h>
#include <sys/vdev_impl.h>
#include <sys/zap.h>
#include <sys/zfs_context.h>
#include <sys/zio.h>

#define SCULPT_ZFS_ROOT_DIR_OBJ 1ULL

struct zfs_vfs_ctx {
    pthread_mutex_t lock;
    char pool[128];
    char dataset[256];
    char vdev_path[512];
    objset_t *os;
    int readonly;
};

static pthread_mutex_t g_kernel_lock = PTHREAD_MUTEX_INITIALIZER;
static int g_kernel_refs = 0;

static void zfs_kernel_acquire(void) {
    pthread_mutex_lock(&g_kernel_lock);
    if (g_kernel_refs == 0)
        kernel_init(SPA_MODE_READ | SPA_MODE_WRITE);
    g_kernel_refs++;
    pthread_mutex_unlock(&g_kernel_lock);
}

static void zfs_kernel_release(void) {
    pthread_mutex_lock(&g_kernel_lock);
    if (g_kernel_refs > 0) {
        g_kernel_refs--;
        if (g_kernel_refs == 0)
            kernel_fini();
    }
    pthread_mutex_unlock(&g_kernel_lock);
}

static nvlist_t *make_file_vdev_nvroot(const char *vdev_path) {
    nvlist_t *nvroot = fnvlist_alloc();
    nvlist_t *file_vdev = fnvlist_alloc();

    fnvlist_add_string(file_vdev, ZPOOL_CONFIG_TYPE, VDEV_TYPE_FILE);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_ID, 0);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_GUID, 0);
    fnvlist_add_string(file_vdev, ZPOOL_CONFIG_PATH, vdev_path);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_ASHIFT, 12);

    const nvlist_t *children[1] = { file_vdev };
    fnvlist_add_string(nvroot, ZPOOL_CONFIG_TYPE, VDEV_TYPE_ROOT);
    fnvlist_add_nvlist_array(nvroot, ZPOOL_CONFIG_CHILDREN, children, 1);
    fnvlist_free(file_vdev);
    return nvroot;
}

static int create_vdev_file(const char *vdev_path, uint64_t size_mb) {
    int fd = open(vdev_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0)
        return -errno;
    uint64_t total = (size_mb ? size_mb : 64) * 1024ULL * 1024ULL;
    static char zeros[32768];
    uint64_t written = 0;
    while (written < total) {
        size_t chunk = (total - written > sizeof(zeros)) ? sizeof(zeros) : (size_t)(total - written);
        ssize_t n = write(fd, zeros, chunk);
        if (n <= 0) {
            int e = errno ? errno : EIO;
            close(fd);
            return -e;
        }
        written += (uint64_t)n;
    }
    fsync(fd);
    close(fd);
    return 0;
}

static int import_existing_pool(const char *pool, const char *vdev_path) {
    int fd = open(vdev_path, O_RDWR);
    if (fd < 0)
        return -errno;

    nvlist_t *label = NULL;
    int nlabels = 0;
    int err = zpool_read_label(fd, &label, &nlabels);
    close(fd);
    if (err != 0 || label == NULL)
        return -EINVAL;

    nvlist_t *vdev_tree = NULL;
    if (nvlist_lookup_nvlist(label, ZPOOL_CONFIG_VDEV_TREE, &vdev_tree) != 0) {
        nvlist_free(label);
        return -EINVAL;
    }

    uint64_t version = fnvlist_lookup_uint64(label, ZPOOL_CONFIG_VERSION);
    uint64_t pool_guid = fnvlist_lookup_uint64(label, ZPOOL_CONFIG_POOL_GUID);
    const char *pool_name = fnvlist_lookup_string(label, ZPOOL_CONFIG_POOL_NAME);
    uint64_t pool_state = fnvlist_lookup_uint64(label, ZPOOL_CONFIG_POOL_STATE);

    nvlist_t *config = fnvlist_alloc();
    fnvlist_add_uint64(config, ZPOOL_CONFIG_VERSION, version);
    fnvlist_add_uint64(config, ZPOOL_CONFIG_POOL_GUID, pool_guid);
    fnvlist_add_string(config, ZPOOL_CONFIG_POOL_NAME, pool_name);
    fnvlist_add_uint64(config, ZPOOL_CONFIG_POOL_STATE, pool_state);

    uint64_t hostid = 0;
    const char *hostname = NULL;
    if (nvlist_lookup_uint64(label, ZPOOL_CONFIG_HOSTID, &hostid) == 0 &&
        nvlist_lookup_string(label, ZPOOL_CONFIG_HOSTNAME, &hostname) == 0) {
        fnvlist_add_uint64(config, ZPOOL_CONFIG_HOSTID, hostid);
        fnvlist_add_string(config, ZPOOL_CONFIG_HOSTNAME, hostname);
    }

    nvlist_t *root = fnvlist_alloc();
    nvlist_t *child = fnvlist_dup(vdev_tree);
    fnvlist_add_string(child, ZPOOL_CONFIG_PATH, vdev_path);
    const nvlist_t *children[1] = { child };
    fnvlist_add_string(root, ZPOOL_CONFIG_TYPE, VDEV_TYPE_ROOT);
    fnvlist_add_uint64(root, ZPOOL_CONFIG_ID, 0ULL);
    fnvlist_add_uint64(root, ZPOOL_CONFIG_GUID, pool_guid);
    fnvlist_add_nvlist_array(root, ZPOOL_CONFIG_CHILDREN, children, 1);
    fnvlist_add_nvlist(config, ZPOOL_CONFIG_VDEV_TREE, root);
    fnvlist_free(child);
    fnvlist_free(root);
    nvlist_free(label);

    nvlist_t *trycfg = spa_tryimport(config);
    if (trycfg != NULL) {
        nvlist_free(config);
        config = trycfg;
    }

    err = spa_import((char *)pool, config, NULL, ZFS_IMPORT_NORMAL);
    nvlist_free(config);
    return err == 0 ? 0 : -err;
}

static int ensure_root_zap(objset_t *os) {
    dmu_object_info_t doi;
    if (dmu_object_info(os, SCULPT_ZFS_ROOT_DIR_OBJ, &doi) == 0)
        return 0;
    dmu_tx_t *tx = dmu_tx_create(os);
    dmu_tx_hold_zap(tx, DMU_NEW_OBJECT, TRUE, NULL);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        return -err;
    }
    err = zap_create_claim(os, SCULPT_ZFS_ROOT_DIR_OBJ, DMU_OT_DIRECTORY_CONTENTS,
                           DMU_OT_NONE, 0, tx);
    dmu_tx_commit(tx);
    if (err == 0)
        txg_wait_synced(dmu_objset_pool(os), 0);
    return err == 0 ? 0 : -err;
}

static int is_dir_obj(objset_t *os, uint64_t obj) {
    dmu_object_info_t doi;
    if (dmu_object_info(os, obj, &doi) != 0)
        return 0;
    return doi.doi_type == DMU_OT_DIRECTORY_CONTENTS;
}

/* Split path into parent directory object + final basename component. */
static int resolve_parent(objset_t *os, const char *path,
                          uint64_t *parent_obj_out, char *leaf_out, size_t leaf_cap) {
    if (!path)
        return -EINVAL;
    while (*path == '/')
        path++;

    size_t len = strlen(path);
    while (len > 0 && path[len - 1] == '/')
        len--;

    if (len == 0) {
        *parent_obj_out = SCULPT_ZFS_ROOT_DIR_OBJ;
        if (leaf_out && leaf_cap > 0)
            leaf_out[0] = '\0';
        return 0;
    }

    uint64_t cur = SCULPT_ZFS_ROOT_DIR_OBJ;
    const char *p = path;
    const char *end = path + len;

    while (p < end) {
        while (p < end && *p == '/')
            p++;
        const char *slash = p;
        while (slash < end && *slash != '/')
            slash++;
        size_t clen = (size_t)(slash - p);
        if (clen == 0 || clen >= leaf_cap)
            return -ENAMETOOLONG;

        char comp[256];
        if (clen >= sizeof(comp))
            return -ENAMETOOLONG;
        memcpy(comp, p, clen);
        comp[clen] = '\0';

        if (slash >= end) {
            *parent_obj_out = cur;
            memcpy(leaf_out, comp, clen + 1);
            return 0;
        }

        if (!is_dir_obj(os, cur))
            return -ENOTDIR;

        uint64_t next_obj = 0;
        if (zap_lookup(os, cur, comp, sizeof(uint64_t), 1, &next_obj) != 0)
            return -ENOENT;
        if (!is_dir_obj(os, next_obj))
            return -ENOTDIR;
        cur = next_obj;
        p = slash + 1;
    }

    return -EINVAL;
}

static int resolve_object(objset_t *os, const char *path, uint64_t *obj_out) {
    uint64_t parent = 0;
    char leaf[256];
    int rc = resolve_parent(os, path, &parent, leaf, sizeof(leaf));
    if (rc != 0)
        return rc;
    if (leaf[0] == '\0') {
        *obj_out = SCULPT_ZFS_ROOT_DIR_OBJ;
        return 0;
    }
    uint64_t obj = 0;
    if (zap_lookup(os, parent, leaf, sizeof(uint64_t), 1, &obj) != 0)
        return -ENOENT;
    *obj_out = obj;
    return 0;
}

extern int genode_memvdev_register(const char *path, void *base, uint64_t size);

int zfs_vfs_register_mem_vdev(const char *vdev_path, void *base, uint64_t size_bytes) {
    return genode_memvdev_register(vdev_path, base, size_bytes);
}

typedef struct {
    void (*fn)(void *);
    void *arg;
} worker_start_t;

static void *worker_trampoline(void *p) {
    worker_start_t ws = *(worker_start_t *)p;
    free(p);
    ws.fn(ws.arg);
    return NULL;
}

int zfs_vfs_start_worker(void (*entry)(void *), void *arg) {
    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 256 * 1024);
    worker_start_t *ws = (worker_start_t *)malloc(sizeof(*ws));
    if (!ws) {
        pthread_attr_destroy(&attr);
        return -1;
    }
    ws->fn = entry;
    ws->arg = arg;
    int rc = pthread_create(&tid, &attr, worker_trampoline, ws);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        free(ws);
        return -1;
    }
    pthread_detach(tid);
    return 0;
}

zfs_vfs_ctx_t *zfs_vfs_mount(const char *vdev_path,
                             const char *pool_name,
                             const char *dataset_name,
                             uint64_t size_mb,
                             const char *compression,
                             int readonly) {
    if (!vdev_path || !pool_name || !dataset_name)
        return NULL;

    int is_mem = (strncmp(vdev_path, "/mem/", 5) == 0);
    zfs_kernel_acquire();
    struct stat st;
    int pool_ready = 0;
    if (!is_mem && stat(vdev_path, &st) == 0 && st.st_size >= 16 * 1024 * 1024) {
        if (import_existing_pool(pool_name, vdev_path) == 0)
            pool_ready = 1;
    }

    if (!pool_ready) {
        if (readonly) {
            zfs_kernel_release();
            return NULL;
        }
        if (!is_mem && create_vdev_file(vdev_path, size_mb) != 0) {
            zfs_kernel_release();
            return NULL;
        }
        nvlist_t *nvroot = make_file_vdev_nvroot(vdev_path);
        nvlist_t *props = fnvlist_alloc();
        fnvlist_add_uint64(props, "feature@lz4_compress", 0);
        fnvlist_add_uint64(props, "feature@zstd_compress", 0);
        int err = spa_create(pool_name, nvroot, props, NULL, NULL);
        fnvlist_free(props);
        fnvlist_free(nvroot);
        if (err != 0) {
            zfs_kernel_release();
            return NULL;
        }
    }

    objset_t *os = NULL;
    int err = dmu_objset_own(dataset_name, DMU_OST_OTHER, readonly ? B_TRUE : B_FALSE, B_FALSE, FTAG, &os);
    if (err != 0 && !readonly) {
        err = dmu_objset_create(dataset_name, DMU_OST_OTHER, 0, NULL, NULL, NULL);
        if (err == 0) {
            uint64_t algo = ZIO_COMPRESS_ZSTD;
            if (compression && strcmp(compression, "lz4") == 0)
                algo = ZIO_COMPRESS_LZ4;
            else if (compression && strcmp(compression, "off") == 0)
                algo = ZIO_COMPRESS_OFF;
            (void)dsl_prop_set_int(dataset_name, "compression", ZPROP_SRC_LOCAL, algo);
            err = dmu_objset_own(dataset_name, DMU_OST_OTHER, B_FALSE, B_FALSE, FTAG, &os);
        }
    }

    if (err != 0 || os == NULL) {
        (void)spa_export(pool_name, NULL, B_TRUE, B_FALSE);
        zfs_kernel_release();
        return NULL;
    }

    if (!readonly && ensure_root_zap(os) != 0) {
        dmu_objset_disown(os, B_FALSE, FTAG);
        (void)spa_export(pool_name, NULL, B_TRUE, B_FALSE);
        zfs_kernel_release();
        return NULL;
    }

    zfs_vfs_ctx_t *ctx = (zfs_vfs_ctx_t *)calloc(1, sizeof(*ctx));
    if (!ctx) {
        dmu_objset_disown(os, B_FALSE, FTAG);
        (void)spa_export(pool_name, NULL, B_TRUE, B_FALSE);
        zfs_kernel_release();
        return NULL;
    }
    pthread_mutex_init(&ctx->lock, NULL);
    snprintf(ctx->pool, sizeof(ctx->pool), "%s", pool_name);
    snprintf(ctx->dataset, sizeof(ctx->dataset), "%s", dataset_name);
    snprintf(ctx->vdev_path, sizeof(ctx->vdev_path), "%s", vdev_path);
    ctx->os = os;
    ctx->readonly = readonly;
    return ctx;
}

void zfs_vfs_unmount(zfs_vfs_ctx_t *ctx) {
    if (!ctx)
        return;
    pthread_mutex_lock(&ctx->lock);
    if (ctx->os) {
        if (!ctx->readonly)
            txg_wait_synced(dmu_objset_pool(ctx->os), 0);
        dmu_objset_disown(ctx->os, B_FALSE, FTAG);
        ctx->os = NULL;
    }
    (void)spa_export(ctx->pool, NULL, B_TRUE, B_FALSE);
    pthread_mutex_unlock(&ctx->lock);
    pthread_mutex_destroy(&ctx->lock);
    free(ctx);
    zfs_kernel_release();
}

int zfs_vfs_stat(zfs_vfs_ctx_t *ctx, const char *path, int *is_dir_out, uint64_t *size_out) {
    if (!ctx || !ctx->os)
        return -EIO;
    pthread_mutex_lock(&ctx->lock);
    uint64_t obj = 0;
    int rc = resolve_object(ctx->os, path, &obj);
    if (rc == 0) {
        if (is_dir_obj(ctx->os, obj)) {
            if (is_dir_out) *is_dir_out = 1;
            if (size_out) *size_out = 0;
        } else {
            uint64_t sz = 0;
            (void)dmu_read(ctx->os, obj, 0, sizeof(sz), &sz, DMU_READ_NO_PREFETCH);
            if (is_dir_out) *is_dir_out = 0;
            if (size_out) *size_out = sz;
        }
    }
    pthread_mutex_unlock(&ctx->lock);
    return rc;
}

int zfs_vfs_mkdir(zfs_vfs_ctx_t *ctx, const char *path) {
    if (!ctx || !ctx->os)
        return -EIO;
    if (ctx->readonly)
        return -EROFS;

    pthread_mutex_lock(&ctx->lock);
    uint64_t parent = 0;
    char leaf[256];
    int rc = resolve_parent(ctx->os, path, &parent, leaf, sizeof(leaf));
    if (rc != 0) {
        pthread_mutex_unlock(&ctx->lock);
        return rc;
    }
    if (leaf[0] == '\0') {
        pthread_mutex_unlock(&ctx->lock);
        return 1; /* root already exists */
    }

    uint64_t existing = 0;
    if (zap_lookup(ctx->os, parent, leaf, sizeof(uint64_t), 1, &existing) == 0) {
        rc = is_dir_obj(ctx->os, existing) ? 1 : -EEXIST;
        pthread_mutex_unlock(&ctx->lock);
        return rc;
    }

    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_zap(tx, DMU_NEW_OBJECT, TRUE, NULL);
    dmu_tx_hold_zap(tx, parent, TRUE, leaf);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }

    uint64_t dir_obj = zap_create(ctx->os, DMU_OT_DIRECTORY_CONTENTS, DMU_OT_NONE, 0, tx);
    err = zap_add(ctx->os, parent, leaf, sizeof(uint64_t), 1, &dir_obj, tx);
    dmu_tx_commit(tx);
    if (err == 0)
        txg_wait_synced(dmu_objset_pool(ctx->os), 0);
    pthread_mutex_unlock(&ctx->lock);
    return err == 0 ? 0 : -err;
}

int zfs_vfs_open_file(zfs_vfs_ctx_t *ctx, const char *path, int create, uint64_t *obj_out) {
    if (!ctx || !ctx->os)
        return -EIO;
    pthread_mutex_lock(&ctx->lock);

    uint64_t parent = 0;
    char leaf[256];
    int rc = resolve_parent(ctx->os, path, &parent, leaf, sizeof(leaf));
    if (rc != 0) {
        pthread_mutex_unlock(&ctx->lock);
        return rc;
    }
    if (leaf[0] == '\0') {
        pthread_mutex_unlock(&ctx->lock);
        return -EISDIR;
    }

    uint64_t obj = 0;
    if (zap_lookup(ctx->os, parent, leaf, sizeof(uint64_t), 1, &obj) == 0) {
        if (is_dir_obj(ctx->os, obj)) {
            pthread_mutex_unlock(&ctx->lock);
            return -EISDIR;
        }
        *obj_out = obj;
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }

    if (!create) {
        pthread_mutex_unlock(&ctx->lock);
        return -ENOENT;
    }
    if (ctx->readonly) {
        pthread_mutex_unlock(&ctx->lock);
        return -EROFS;
    }

    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_bonus(tx, DMU_NEW_OBJECT);
    dmu_tx_hold_write(tx, DMU_NEW_OBJECT, 0, sizeof(uint64_t));
    dmu_tx_hold_zap(tx, parent, TRUE, leaf);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }

    obj = dmu_object_alloc(ctx->os, DMU_OT_PLAIN_FILE_CONTENTS, 131072, DMU_OT_NONE, 0, tx);
    uint64_t zero_sz = 0;
    dmu_write(ctx->os, obj, 0, sizeof(zero_sz), &zero_sz, tx, 0);
    err = zap_add(ctx->os, parent, leaf, sizeof(uint64_t), 1, &obj, tx);
    dmu_tx_commit(tx);
    if (err == 0)
        *obj_out = obj;
    pthread_mutex_unlock(&ctx->lock);
    return err == 0 ? 0 : -err;
}

int zfs_vfs_read(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t offset,
                 void *buf, size_t len, size_t *bytes_read_out) {
    if (!ctx || !ctx->os)
        return -EIO;
    pthread_mutex_lock(&ctx->lock);
    uint64_t sz = 0;
    int err = dmu_read(ctx->os, obj, 0, sizeof(sz), &sz, DMU_READ_NO_PREFETCH);
    if (err != 0) {
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }
    if (offset >= sz || len == 0) {
        *bytes_read_out = 0;
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }
    uint64_t avail = sz - offset;
    size_t to_read = (avail < (uint64_t)len) ? (size_t)avail : len;
    err = dmu_read(ctx->os, obj, sizeof(uint64_t) + offset, to_read, buf, DMU_READ_PREFETCH);
    if (err == 0)
        *bytes_read_out = to_read;
    pthread_mutex_unlock(&ctx->lock);
    return err == 0 ? 0 : -err;
}

int zfs_vfs_write(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t offset,
                  const void *buf, size_t len) {
    if (!ctx || !ctx->os)
        return -EIO;
    if (ctx->readonly)
        return -EROFS;
    if (len == 0)
        return 0;

    pthread_mutex_lock(&ctx->lock);
    uint64_t cur_sz = 0;
    (void)dmu_read(ctx->os, obj, 0, sizeof(cur_sz), &cur_sz, DMU_READ_NO_PREFETCH);
    uint64_t end_pos = offset + (uint64_t)len;
    uint64_t new_sz = (end_pos > cur_sz) ? end_pos : cur_sz;

    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_write(tx, obj, 0, sizeof(uint64_t));
    dmu_tx_hold_write(tx, obj, sizeof(uint64_t) + offset, len);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }

    dmu_write(ctx->os, obj, sizeof(uint64_t) + offset, len, buf, tx, 0);
    if (new_sz != cur_sz)
        dmu_write(ctx->os, obj, 0, sizeof(new_sz), &new_sz, tx, 0);
    dmu_tx_commit(tx);
    pthread_mutex_unlock(&ctx->lock);
    return 0;
}

int zfs_vfs_truncate(zfs_vfs_ctx_t *ctx, uint64_t obj, uint64_t new_size) {
    if (!ctx || !ctx->os)
        return -EIO;
    if (ctx->readonly)
        return -EROFS;

    pthread_mutex_lock(&ctx->lock);
    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_write(tx, obj, 0, sizeof(uint64_t));
    dmu_tx_hold_free(tx, obj, sizeof(uint64_t) + new_size, DMU_OBJECT_END);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }
    (void)dmu_free_range(ctx->os, obj, sizeof(uint64_t) + new_size, DMU_OBJECT_END, tx);
    dmu_write(ctx->os, obj, 0, sizeof(new_size), &new_size, tx, 0);
    dmu_tx_commit(tx);
    pthread_mutex_unlock(&ctx->lock);
    return 0;
}

void zfs_vfs_sync(zfs_vfs_ctx_t *ctx) {
    if (!ctx || !ctx->os || ctx->readonly)
        return;
    pthread_mutex_lock(&ctx->lock);
    txg_wait_synced(dmu_objset_pool(ctx->os), 0);
    pthread_mutex_unlock(&ctx->lock);
}

unsigned zfs_vfs_num_dirent(zfs_vfs_ctx_t *ctx, const char *dir_path) {
    if (!ctx || !ctx->os)
        return 0;
    pthread_mutex_lock(&ctx->lock);
    uint64_t dir_obj = 0;
    if (resolve_object(ctx->os, dir_path, &dir_obj) != 0 || !is_dir_obj(ctx->os, dir_obj)) {
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }
    uint64_t count = 0;
    (void)zap_count(ctx->os, dir_obj, &count);
    pthread_mutex_unlock(&ctx->lock);
    return (unsigned)count;
}

int zfs_vfs_readdir(zfs_vfs_ctx_t *ctx, const char *dir_path, unsigned index,
                    char *name_out, size_t name_cap, int *is_dir_out) {
    if (!ctx || !ctx->os)
        return -EIO;
    pthread_mutex_lock(&ctx->lock);
    uint64_t dir_obj = 0;
    int rc = resolve_object(ctx->os, dir_path, &dir_obj);
    if (rc != 0 || !is_dir_obj(ctx->os, dir_obj)) {
        pthread_mutex_unlock(&ctx->lock);
        return rc != 0 ? rc : -ENOTDIR;
    }

    zap_cursor_t zc;
    zap_attribute_t *za = zap_attribute_alloc();
    unsigned i = 0;
    int found = 0;
    for (zap_cursor_init(&zc, ctx->os, dir_obj);
         zap_cursor_retrieve(&zc, za) == 0;
         zap_cursor_advance(&zc)) {
        if (i == index) {
            snprintf(name_out, name_cap, "%s", za->za_name);
            if (is_dir_out)
                *is_dir_out = is_dir_obj(ctx->os, za->za_first_integer);
            found = 1;
            break;
        }
        i++;
    }
    zap_cursor_fini(&zc);
    zap_attribute_free(za);
    pthread_mutex_unlock(&ctx->lock);
    return found ? 0 : 1;
}

int zfs_vfs_unlink(zfs_vfs_ctx_t *ctx, const char *path) {
    if (!ctx || !ctx->os)
        return -EIO;
    if (ctx->readonly)
        return -EROFS;

    pthread_mutex_lock(&ctx->lock);
    uint64_t parent = 0;
    char leaf[256];
    int rc = resolve_parent(ctx->os, path, &parent, leaf, sizeof(leaf));
    if (rc != 0 || leaf[0] == '\0') {
        pthread_mutex_unlock(&ctx->lock);
        return rc != 0 ? rc : -EBUSY;
    }

    uint64_t obj = 0;
    if (zap_lookup(ctx->os, parent, leaf, sizeof(uint64_t), 1, &obj) != 0) {
        pthread_mutex_unlock(&ctx->lock);
        return -ENOENT;
    }

    if (is_dir_obj(ctx->os, obj)) {
        uint64_t cnt = 0;
        (void)zap_count(ctx->os, obj, &cnt);
        if (cnt > 0) {
            pthread_mutex_unlock(&ctx->lock);
            return -ENOTEMPTY;
        }
    }

    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_zap(tx, parent, FALSE, leaf);
    dmu_tx_hold_free(tx, obj, 0, DMU_OBJECT_END);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }
    err = zap_remove(ctx->os, parent, leaf, tx);
    if (err == 0)
        (void)dmu_object_free(ctx->os, obj, tx);
    dmu_tx_commit(tx);
    if (err == 0)
        txg_wait_synced(dmu_objset_pool(ctx->os), 0);
    pthread_mutex_unlock(&ctx->lock);
    return err == 0 ? 0 : -err;
}

int zfs_vfs_rename(zfs_vfs_ctx_t *ctx, const char *from_path, const char *to_path) {
    if (!ctx || !ctx->os)
        return -EIO;
    if (ctx->readonly)
        return -EROFS;

    pthread_mutex_lock(&ctx->lock);
    uint64_t from_parent = 0, to_parent = 0;
    char from_leaf[256], to_leaf[256];
    int rc = resolve_parent(ctx->os, from_path, &from_parent, from_leaf, sizeof(from_leaf));
    if (rc != 0 || from_leaf[0] == '\0') {
        pthread_mutex_unlock(&ctx->lock);
        return rc != 0 ? rc : -EINVAL;
    }
    rc = resolve_parent(ctx->os, to_path, &to_parent, to_leaf, sizeof(to_leaf));
    if (rc != 0 || to_leaf[0] == '\0') {
        pthread_mutex_unlock(&ctx->lock);
        return rc != 0 ? rc : -EINVAL;
    }

    uint64_t obj = 0;
    if (zap_lookup(ctx->os, from_parent, from_leaf, sizeof(uint64_t), 1, &obj) != 0) {
        pthread_mutex_unlock(&ctx->lock);
        return -ENOENT;
    }

    uint64_t replaced_obj = 0;
    int has_dest = (zap_lookup(ctx->os, to_parent, to_leaf, sizeof(uint64_t), 1, &replaced_obj) == 0);

    dmu_tx_t *tx = dmu_tx_create(ctx->os);
    dmu_tx_hold_zap(tx, from_parent, FALSE, from_leaf);
    dmu_tx_hold_zap(tx, to_parent, TRUE, to_leaf);
    if (has_dest)
        dmu_tx_hold_free(tx, replaced_obj, 0, DMU_OBJECT_END);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        dmu_tx_abort(tx);
        pthread_mutex_unlock(&ctx->lock);
        return -err;
    }

    if (has_dest) {
        (void)zap_remove(ctx->os, to_parent, to_leaf, tx);
        (void)dmu_object_free(ctx->os, replaced_obj, tx);
    }
    err = zap_remove(ctx->os, from_parent, from_leaf, tx);
    if (err == 0)
        err = zap_add(ctx->os, to_parent, to_leaf, sizeof(uint64_t), 1, &obj, tx);
    dmu_tx_commit(tx);
    if (err == 0)
        txg_wait_synced(dmu_objset_pool(ctx->os), 0);
    pthread_mutex_unlock(&ctx->lock);
    return err == 0 ? 0 : -err;
}
