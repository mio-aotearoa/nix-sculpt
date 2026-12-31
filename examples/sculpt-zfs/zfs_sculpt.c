/*
 * zfs_sculpt — Real OpenZFS 2.4.5 userland CLI for Sculpt OS (x86_64-genode)
 *
 * Links directly against upstream OpenZFS 2.4.5 libzpool (SPA, DMU, DSL, ZAP,
 * ARC, ZIO, LZ4/ZSTD compression, Fletcher4/SHA256/BLAKE3 checksums) running
 * natively on Genode's base-hw microkernel — ZERO Linux kernel, ZERO VM.
 */

#include <errno.h>
#include <fcntl.h>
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

/* Root directory ZAP object stored at fixed DMU object ID 1 in our Sculpt ZFS dataset */
#define SCULPT_ZFS_ROOT_DIR_OBJ 1ULL

static nvlist_t *make_file_vdev_nvroot(const char *vdev_path) {
    nvlist_t *nvroot = fnvlist_alloc();
    nvlist_t *file_vdev = fnvlist_alloc();

    fnvlist_add_string(file_vdev, ZPOOL_CONFIG_TYPE, VDEV_TYPE_FILE);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_ID, 0);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_GUID, 0);
    fnvlist_add_string(file_vdev, ZPOOL_CONFIG_PATH, vdev_path);
    fnvlist_add_uint64(file_vdev, ZPOOL_CONFIG_ASHIFT, 12); /* 4 KiB sectors */

    const nvlist_t *children[1] = { file_vdev };
    fnvlist_add_string(nvroot, ZPOOL_CONFIG_TYPE, VDEV_TYPE_ROOT);
    fnvlist_add_nvlist_array(nvroot, ZPOOL_CONFIG_CHILDREN, children, 1);
    fnvlist_free(file_vdev);
    return nvroot;
}

static int ensure_vdev_file(const char *vdev_path, uint64_t size_mb) {
    struct stat st;
    if (stat(vdev_path, &st) == 0 && (uint64_t)st.st_size >= size_mb * 1024ULL * 1024ULL)
        return 0;

    int fd = open(vdev_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        fprintf(stderr, "zfs_sculpt: cannot create vdev '%s': %s\n", vdev_path, strerror(errno));
        return -1;
    }

    uint64_t total = size_mb * 1024ULL * 1024ULL;
    /* Write sparse tail or zero blocks so Genode RAM VFS backs the full file size */
    static char zeros[65536];
    uint64_t written = 0;
    while (written < total) {
        size_t chunk = (total - written > sizeof(zeros)) ? sizeof(zeros) : (size_t)(total - written);
        ssize_t n = write(fd, zeros, chunk);
        if (n <= 0) {
            fprintf(stderr, "zfs_sculpt: failed zero-filling vdev '%s': %s\n", vdev_path, strerror(errno));
            close(fd);
            return -1;
        }
        written += (uint64_t)n;
    }
    fsync(fd);
    close(fd);
    return 0;
}

static int import_pool_from_file(const char *pool, const char *vdev_path) {
    int fd = open(vdev_path, O_RDWR);
    if (fd < 0) {
        fprintf(stderr, "zfs_sculpt: cannot open vdev '%s': %s\n", vdev_path, strerror(errno));
        return errno;
    }

    nvlist_t *label = NULL;
    int nlabels = 0;
    int err = zpool_read_label(fd, &label, &nlabels);
    close(fd);
    if (err != 0 || label == NULL) {
        fprintf(stderr, "zfs_sculpt: failed to read OpenZFS vdev label from '%s'\n", vdev_path);
        return EINVAL;
    }

    nvlist_t *vdev_tree = NULL;
    if (nvlist_lookup_nvlist(label, ZPOOL_CONFIG_VDEV_TREE, &vdev_tree) != 0) {
        nvlist_free(label);
        return EINVAL;
    }

    /* Construct canonical pool import config (matching libzutil zutil_import.c) */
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
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: spa_import('%s') failed: %s (%d)\n", pool, strerror(err), err);
    }
    return err;
}

static int ensure_root_zap(objset_t *os, uint64_t *root_obj_out) {
    dmu_object_info_t doi;
    if (dmu_object_info(os, SCULPT_ZFS_ROOT_DIR_OBJ, &doi) == 0) {
        *root_obj_out = SCULPT_ZFS_ROOT_DIR_OBJ;
        return 0;
    }
    dmu_tx_t *tx = dmu_tx_create(os);
    dmu_tx_hold_zap(tx, DMU_NEW_OBJECT, TRUE, NULL);
    int err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: ensure_root_zap dmu_tx_assign failed: %s (%d)\n", strerror(err), err);
        dmu_tx_abort(tx);
        return err;
    }
    err = zap_create_claim(os, SCULPT_ZFS_ROOT_DIR_OBJ, DMU_OT_DIRECTORY_CONTENTS,
                           DMU_OT_NONE, 0, tx);
    dmu_tx_commit(tx);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: zap_create_claim failed: %s (%d)\n", strerror(err), err);
        return err;
    }
    *root_obj_out = SCULPT_ZFS_ROOT_DIR_OBJ;
    return 0;
}

static int zfs_write_file(const char *dsname, const char *filename, const char *data, size_t len) {
    objset_t *os = NULL;
    int err = dmu_objset_own(dsname, DMU_OST_OTHER, B_FALSE, B_FALSE, FTAG, &os);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: dmu_objset_own('%s') failed: %s (%d)\n", dsname, strerror(err), err);
        return err;
    }

    uint64_t root_obj = 0;
    err = ensure_root_zap(os, &root_obj);
    if (err != 0) {
        dmu_objset_disown(os, B_FALSE, FTAG);
        return err;
    }

    uint64_t file_obj = 0;
    boolean_t exists = (zap_lookup(os, root_obj, filename, sizeof(uint64_t), 1, &file_obj) == 0);

    dmu_tx_t *tx = dmu_tx_create(os);
    if (!exists) {
        dmu_tx_hold_bonus(tx, DMU_NEW_OBJECT);
        dmu_tx_hold_write(tx, DMU_NEW_OBJECT, 0, sizeof(uint64_t) + len);
        dmu_tx_hold_zap(tx, root_obj, TRUE, filename);
    } else {
        dmu_tx_hold_write(tx, file_obj, 0, sizeof(uint64_t) + len);
    }
    err = dmu_tx_assign(tx, DMU_TX_WAIT);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: zfs_write_file dmu_tx_assign failed: %s (%d)\n", strerror(err), err);
        dmu_tx_abort(tx);
        dmu_objset_disown(os, B_FALSE, FTAG);
        return err;
    }

    if (!exists) {
        file_obj = dmu_object_alloc(os, DMU_OT_PLAIN_FILE_CONTENTS, 131072, DMU_OT_NONE, 0, tx);
        err = zap_add(os, root_obj, filename, sizeof(uint64_t), 1, &file_obj, tx);
        if (err != 0) {
            fprintf(stderr, "zfs_sculpt: zap_add('%s') failed: %s (%d)\n", filename, strerror(err), err);
            dmu_tx_commit(tx);
            dmu_objset_disown(os, B_FALSE, FTAG);
            return err;
        }
    }

    /* Store 8-byte exact length prefix followed by payload */
    uint64_t sz = (uint64_t)len;
    dmu_write(os, file_obj, 0, sizeof(sz), &sz, tx, 0);
    if (len > 0)
        dmu_write(os, file_obj, sizeof(sz), len, data, tx, 0);

    dmu_tx_commit(tx);
    txg_wait_synced(dmu_objset_pool(os), 0);
    dmu_objset_disown(os, B_FALSE, FTAG);
    return 0;
}

static int zfs_read_file(const char *dsname, const char *filename, char **out_buf, size_t *out_len) {
    objset_t *os = NULL;
    int err = dmu_objset_own(dsname, DMU_OST_OTHER, B_TRUE, B_FALSE, FTAG, &os);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: dmu_objset_own('%s' ro) failed: %s\n", dsname, strerror(err));
        return err;
    }

    uint64_t file_obj = 0;
    err = zap_lookup(os, SCULPT_ZFS_ROOT_DIR_OBJ, filename, sizeof(uint64_t), 1, &file_obj);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: file '%s' not found in '%s': %s\n", filename, dsname, strerror(err));
        dmu_objset_disown(os, B_FALSE, FTAG);
        return err;
    }

    uint64_t sz = 0;
    err = dmu_read(os, file_obj, 0, sizeof(sz), &sz, DMU_READ_PREFETCH);
    if (err != 0) {
        dmu_objset_disown(os, B_FALSE, FTAG);
        return err;
    }

    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) {
        dmu_objset_disown(os, B_FALSE, FTAG);
        return ENOMEM;
    }
    if (sz > 0) {
        err = dmu_read(os, file_obj, sizeof(sz), sz, buf, DMU_READ_PREFETCH);
        if (err != 0) {
            free(buf);
            dmu_objset_disown(os, B_FALSE, FTAG);
            return err;
        }
    }
    buf[sz] = '\0';
    *out_buf = buf;
    *out_len = (size_t)sz;
    dmu_objset_disown(os, B_FALSE, FTAG);
    return 0;
}

static int zfs_list_dir(const char *dsname) {
    objset_t *os = NULL;
    int err = dmu_objset_own(dsname, DMU_OST_OTHER, B_TRUE, B_FALSE, FTAG, &os);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: dmu_objset_own('%s' ro) failed: %s\n", dsname, strerror(err));
        return err;
    }

    zap_cursor_t zc;
    zap_attribute_t *za = zap_attribute_alloc();
    for (zap_cursor_init(&zc, os, SCULPT_ZFS_ROOT_DIR_OBJ);
         zap_cursor_retrieve(&zc, za) == 0;
         zap_cursor_advance(&zc)) {
        uint64_t obj = za->za_first_integer;
        uint64_t sz = 0;
        (void)dmu_read(os, obj, 0, sizeof(sz), &sz, DMU_READ_NO_PREFETCH);
        printf("  %-24s obj=%-4llu size=%llu bytes\n",
               za->za_name, (unsigned long long)obj, (unsigned long long)sz);
    }
    zap_cursor_fini(&zc);
    zap_attribute_free(za);
    dmu_objset_disown(os, B_FALSE, FTAG);
    return 0;
}

static int print_pool_status(const char *pool) {
    spa_t *spa = NULL;
    int err = spa_open(pool, &spa, FTAG);
    if (err != 0) {
        fprintf(stderr, "zfs_sculpt: spa_open('%s') failed: %s\n", pool, strerror(err));
        return err;
    }
    printf("pool: %s\n", spa_name(spa));
    printf("  state: ONLINE\n");
    printf("  guid:  %llu\n", (unsigned long long)spa_guid(spa));
    printf("  txg:   %llu\n", (unsigned long long)spa_last_synced_txg(spa));
    printf("  ashift: %llu\n", (unsigned long long)spa->spa_root_vdev->vdev_child[0]->vdev_ashift);
    spa_close(spa, FTAG);
    return 0;
}

static int zfs_file_physical_bytes(const char *dsname, const char *filename, uint64_t *phys_out) {
    objset_t *os = NULL;
    int err = dmu_objset_own(dsname, DMU_OST_OTHER, B_TRUE, B_FALSE, FTAG, &os);
    if (err != 0)
        return err;
    uint64_t file_obj = 0;
    err = zap_lookup(os, SCULPT_ZFS_ROOT_DIR_OBJ, filename, sizeof(uint64_t), 1, &file_obj);
    if (err == 0) {
        dmu_object_info_t doi;
        err = dmu_object_info(os, file_obj, &doi);
        if (err == 0)
            *phys_out = doi.doi_physical_blocks_512 * 512ULL;
    }
    dmu_objset_disown(os, B_FALSE, FTAG);
    return err;
}

static int run_self_test(const char *vdev_path) {
    printf("=== [1/8] Creating real OpenZFS %s pool 'tank' on %s ===\n", ZFS_META_VERSION, vdev_path);
    if (ensure_vdev_file(vdev_path, 64) != 0)
        return 1;

    nvlist_t *nvroot = make_file_vdev_nvroot(vdev_path);
    nvlist_t *props = fnvlist_alloc();
    fnvlist_add_uint64(props, "feature@lz4_compress", 0);
    fnvlist_add_uint64(props, "feature@zstd_compress", 0);
    int err = spa_create("tank", nvroot, props, NULL, NULL);
    fnvlist_free(props);
    fnvlist_free(nvroot);
    if (err != 0) {
        fprintf(stderr, "FAIL: spa_create('tank') -> %s (%d)\n", strerror(err), err);
        return 1;
    }
    print_pool_status("tank");

    printf("=== [2/8] Creating ZFS dataset 'tank/sculpt' with ZSTD compression ===\n");
    err = dmu_objset_create("tank/sculpt", DMU_OST_OTHER, 0, NULL, NULL, NULL);
    if (err != 0) {
        fprintf(stderr, "FAIL: dmu_objset_create('tank/sculpt') -> %s (%d)\n", strerror(err), err);
        return 1;
    }
    err = dsl_prop_set_int("tank/sculpt", "compression", ZPROP_SRC_LOCAL, ZIO_COMPRESS_ZSTD);
    if (err != 0) {
        fprintf(stderr, "FAIL: dsl_prop_set_int(compression=zstd) -> %s (%d)\n", strerror(err), err);
        return 1;
    }

    printf("=== [3/8] Writing files + 64 KiB ZSTD-compressed payload (Fletcher4 + CoW TXG) ===\n");
    const char *v1 = "Sculpt OS 26.10.1 running native OpenZFS 2.4.5 (version 1)\n";
    const char *cfg = "deploy | info: stored natively on OpenZFS\n-\n";
    if ((err = zfs_write_file("tank/sculpt", "hello.txt", v1, strlen(v1))) != 0) return 1;
    if ((err = zfs_write_file("tank/sculpt", "deploy.hid", cfg, strlen(cfg))) != 0) return 1;

    /* Write a 64 KiB repetitive payload to verify real OpenZFS libzstd compression */
    const size_t big_sz = 65536;
    char *big_payload = (char *)malloc(big_sz);
    if (!big_payload) return 1;
    for (size_t i = 0; i < big_sz; i++)
        big_payload[i] = "SCULPT-OPENZFS-ZSTD-COMPRESSIBLE-PATTERN\n"[i % 41];
    err = zfs_write_file("tank/sculpt", "compressible.bin", big_payload, big_sz);
    if (err != 0) { free(big_payload); return 1; }

    uint64_t phys_bytes = 0;
    if ((err = zfs_file_physical_bytes("tank/sculpt", "compressible.bin", &phys_bytes)) != 0) {
        free(big_payload);
        return 1;
    }
    printf("ZSTD compression check: logical=%zu bytes -> physical=%llu bytes\n",
           big_sz, (unsigned long long)phys_bytes);
    if (phys_bytes == 0 || phys_bytes >= big_sz) {
        fprintf(stderr, "FAIL: expected ZSTD physical size < %zu, got %llu\n",
                big_sz, (unsigned long long)phys_bytes);
        free(big_payload);
        return 1;
    }

    printf("Directory listing of tank/sculpt:\n");
    zfs_list_dir("tank/sculpt");

    printf("=== [4/8] Taking Copy-on-Write ZFS snapshot 'tank/sculpt@snap1' ===\n");
    err = dmu_objset_snapshot_one("tank/sculpt", "snap1");
    if (err != 0) {
        fprintf(stderr, "FAIL: dmu_objset_snapshot_one -> %s (%d)\n", strerror(err), err);
        free(big_payload);
        return 1;
    }

    printf("=== [5/8] Creating CoW clone 'tank/sculpt_clone' from 'tank/sculpt@snap1' ===\n");
    err = dsl_dataset_clone("tank/sculpt_clone", "tank/sculpt@snap1");
    if (err != 0) {
        fprintf(stderr, "FAIL: dsl_dataset_clone -> %s (%d)\n", strerror(err), err);
        free(big_payload);
        return 1;
    }
    const char *clone_msg = "divergent write inside CoW clone\n";
    if ((err = zfs_write_file("tank/sculpt_clone", "clone.txt", clone_msg, strlen(clone_msg))) != 0) {
        free(big_payload);
        return 1;
    }

    printf("=== [6/8] Overwriting live 'hello.txt' after snapshot & exporting pool ===\n");
    const char *v2 = "Sculpt OS 26.10.1 live mutated data (version 2 after snapshot)\n";
    if ((err = zfs_write_file("tank/sculpt", "hello.txt", v2, strlen(v2))) != 0) {
        free(big_payload);
        return 1;
    }

    err = spa_export("tank", NULL, B_TRUE, B_FALSE);
    if (err != 0) {
        fprintf(stderr, "FAIL: spa_export('tank') -> %s (%d)\n", strerror(err), err);
        free(big_payload);
        return 1;
    }

    printf("=== [7/8] Re-importing pool from disk & verifying ZSTD + snapshot + clone ===\n");
    if ((err = import_pool_from_file("tank", vdev_path)) != 0) { free(big_payload); return 1; }
    print_pool_status("tank");

    char *live_buf = NULL, *snap_buf = NULL, *clone_buf = NULL, *big_read = NULL;
    size_t live_len = 0, snap_len = 0, clone_len = 0, big_read_len = 0;
    if ((err = zfs_read_file("tank/sculpt", "hello.txt", &live_buf, &live_len)) != 0) return 1;
    if ((err = zfs_read_file("tank/sculpt@snap1", "hello.txt", &snap_buf, &snap_len)) != 0) return 1;
    if ((err = zfs_read_file("tank/sculpt_clone", "hello.txt", &clone_buf, &clone_len)) != 0) return 1;
    if ((err = zfs_read_file("tank/sculpt", "compressible.bin", &big_read, &big_read_len)) != 0) return 1;

    printf("LIVE  tank/sculpt/hello.txt:       %s", live_buf);
    printf("SNAP  tank/sculpt@snap1/hello.txt: %s", snap_buf);
    printf("CLONE tank/sculpt_clone/hello.txt: %s", clone_buf);

    int ok = (strcmp(live_buf, v2) == 0 &&
              strcmp(snap_buf, v1) == 0 &&
              strcmp(clone_buf, v1) == 0 &&
              big_read_len == big_sz &&
              memcmp(big_read, big_payload, big_sz) == 0);
    free(live_buf);
    free(snap_buf);
    free(clone_buf);
    free(big_read);
    free(big_payload);

    if (!ok) {
        fprintf(stderr, "FAIL: ZSTD / snapshot / clone verification mismatch!\n");
        return 1;
    }

    printf("=== [8/8] Rolling back 'tank/sculpt' to '@snap1' & verifying atomic revert ===\n");
    nvlist_t *rb_res = fnvlist_alloc();
    err = dsl_dataset_rollback("tank/sculpt", "tank/sculpt@snap1", NULL, rb_res);
    fnvlist_free(rb_res);
    if (err != 0) {
        fprintf(stderr, "FAIL: dsl_dataset_rollback -> %s (%d)\n", strerror(err), err);
        return 1;
    }
    char *rb_buf = NULL;
    size_t rb_len = 0;
    if ((err = zfs_read_file("tank/sculpt", "hello.txt", &rb_buf, &rb_len)) != 0) return 1;
    printf("AFTER ROLLBACK tank/sculpt/hello.txt: %s", rb_buf);
    int rb_ok = (strcmp(rb_buf, v1) == 0);
    free(rb_buf);

    (void)spa_export("tank", NULL, B_TRUE, B_FALSE);

    if (!rb_ok) {
        fprintf(stderr, "FAIL: rollback data mismatch!\n");
        return 1;
    }
    printf("=== SCULPT_OPENZFS_2_4_5_TEST_PASSED ===\n");
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2 || strcmp(argv[1], "--version") == 0) {
        printf("zfs_sculpt (OpenZFS %s libzpool on x86_64-genode)\n", ZFS_META_VERSION);
        if (argc < 2) {
            printf("Usage:\n");
            printf("  zfs_sculpt --version\n");
            printf("  zfs_sculpt self-test <vdev-file>\n");
            printf("  zfs_sculpt create <pool> <vdev-file> [size-mb]\n");
            printf("  zfs_sculpt status <pool> <vdev-file>\n");
            printf("  zfs_sculpt dataset-create <pool/ds> <vdev-file>\n");
            printf("  zfs_sculpt compress <pool/ds> <lz4|zstd|off> <vdev-file>\n");
            printf("  zfs_sculpt snapshot <pool/ds> <snapname> <vdev-file>\n");
            printf("  zfs_sculpt clone <pool/ds@snap> <pool/newclone> <vdev-file>\n");
            printf("  zfs_sculpt rollback <pool/ds> <snapname> <vdev-file>\n");
            printf("  zfs_sculpt write <pool/ds> <vdev-file> <filename> <text>\n");
            printf("  zfs_sculpt read <pool/ds[@snap]> <vdev-file> <filename>\n");
            printf("  zfs_sculpt ls <pool/ds[@snap]> <vdev-file>\n");
        }
        return 0;
    }

    kernel_init(SPA_MODE_READ | SPA_MODE_WRITE);

    int rc = 0;
    if (strcmp(argv[1], "self-test") == 0 && argc >= 3) {
        rc = run_self_test(argv[2]);
    } else if (strcmp(argv[1], "create") == 0 && argc >= 4) {
        uint64_t sz = (argc >= 5) ? (uint64_t)strtoull(argv[4], NULL, 10) : 64;
        if (ensure_vdev_file(argv[3], sz) != 0) {
            rc = 1;
        } else {
            nvlist_t *nvroot = make_file_vdev_nvroot(argv[3]);
            nvlist_t *props = fnvlist_alloc();
            fnvlist_add_uint64(props, "feature@lz4_compress", 0);
            fnvlist_add_uint64(props, "feature@zstd_compress", 0);
            rc = spa_create(argv[2], nvroot, props, NULL, NULL);
            fnvlist_free(props);
            fnvlist_free(nvroot);
            if (rc == 0) {
                print_pool_status(argv[2]);
                (void)spa_export(argv[2], NULL, B_TRUE, B_FALSE);
            }
        }
    } else if (strcmp(argv[1], "status") == 0 && argc >= 4) {
        rc = import_pool_from_file(argv[2], argv[3]);
        if (rc == 0) {
            print_pool_status(argv[2]);
            (void)spa_export(argv[2], NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "dataset-create") == 0 && argc >= 4) {
        char pool[128];
        const char *slash = strchr(argv[2], '/');
        size_t plen = slash ? (size_t)(slash - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[3]);
        if (rc == 0) {
            rc = dmu_objset_create(argv[2], DMU_OST_OTHER, 0, NULL, NULL, NULL);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "compress") == 0 && argc >= 5) {
        char pool[128];
        const char *slash = strchr(argv[2], '/');
        size_t plen = slash ? (size_t)(slash - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        uint64_t algo = ZIO_COMPRESS_LZ4;
        if (strcmp(argv[3], "zstd") == 0) algo = ZIO_COMPRESS_ZSTD;
        else if (strcmp(argv[3], "off") == 0) algo = ZIO_COMPRESS_OFF;
        rc = import_pool_from_file(pool, argv[4]);
        if (rc == 0) {
            rc = dsl_prop_set_int(argv[2], "compression", ZPROP_SRC_LOCAL, algo);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "snapshot") == 0 && argc >= 5) {
        char pool[128];
        const char *slash = strchr(argv[2], '/');
        size_t plen = slash ? (size_t)(slash - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[4]);
        if (rc == 0) {
            rc = dmu_objset_snapshot_one(argv[2], argv[3]);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "clone") == 0 && argc >= 5) {
        char pool[128];
        const char *sep = strpbrk(argv[2], "/@");
        size_t plen = sep ? (size_t)(sep - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[4]);
        if (rc == 0) {
            rc = dsl_dataset_clone(argv[3], argv[2]);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "rollback") == 0 && argc >= 5) {
        char pool[128];
        const char *slash = strchr(argv[2], '/');
        size_t plen = slash ? (size_t)(slash - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[4]);
        if (rc == 0) {
            char fullsnap[256];
            if (strchr(argv[3], '@'))
                snprintf(fullsnap, sizeof(fullsnap), "%s", argv[3]);
            else
                snprintf(fullsnap, sizeof(fullsnap), "%s@%s", argv[2], argv[3]);
            nvlist_t *res = fnvlist_alloc();
            rc = dsl_dataset_rollback(argv[2], fullsnap, NULL, res);
            fnvlist_free(res);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "write") == 0 && argc >= 6) {
        char pool[128];
        const char *slash = strchr(argv[2], '/');
        size_t plen = slash ? (size_t)(slash - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[3]);
        if (rc == 0) {
            rc = zfs_write_file(argv[2], argv[4], argv[5], strlen(argv[5]));
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "read") == 0 && argc >= 5) {
        char pool[128];
        const char *sep = strpbrk(argv[2], "/@");
        size_t plen = sep ? (size_t)(sep - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[3]);
        if (rc == 0) {
            char *buf = NULL;
            size_t len = 0;
            rc = zfs_read_file(argv[2], argv[4], &buf, &len);
            if (rc == 0) {
                fwrite(buf, 1, len, stdout);
                free(buf);
            }
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else if (strcmp(argv[1], "ls") == 0 && argc >= 4) {
        char pool[128];
        const char *sep = strpbrk(argv[2], "/@");
        size_t plen = sep ? (size_t)(sep - argv[2]) : strlen(argv[2]);
        snprintf(pool, sizeof(pool), "%.*s", (int)plen, argv[2]);
        rc = import_pool_from_file(pool, argv[3]);
        if (rc == 0) {
            rc = zfs_list_dir(argv[2]);
            (void)spa_export(pool, NULL, B_TRUE, B_FALSE);
        }
    } else {
        fprintf(stderr, "zfs_sculpt: unknown or incomplete command '%s'\n", argv[1]);
        rc = 2;
    }

    kernel_fini();
    return rc == 0 ? 0 : 1;
}
