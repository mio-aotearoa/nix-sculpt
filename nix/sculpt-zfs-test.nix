# Live QEMU/KVM test for native OpenZFS 2.4.5 (`libzpool` + `zfs_sculpt` + `vfs_zfs.lib.so`) on Sculpt OS (base-hw)
#
# Boots Genode's base-hw microkernel in QEMU/KVM (ZERO Linux kernel, ZERO VM) and runs:
#   Phase 1: `/bin/zfs_sculpt self-test /tmp/tank.img`
#     - Pool create, dataset create with ZSTD compression (16:1 physical < logical verified),
#       CoW snapshot, CoW clone, live overwrite, pool export, disk re-import, atomic rollback
#   Phase 2: `/bin/vfs_zfs_test` (pure POSIX binary with ZERO OpenZFS linkage!)
#     - Dynamically loads `vfs_zfs.lib.so` via Genode `<vfs> + dir zfs | + zfs | ...`
#     - Executes POSIX `mkdir`, `open`, `write`, `fsync`, `stat`, `opendir`/`readdir`,
#       `rename`, `unlink`, `read` directly on `/zfs` backed by OpenZFS 2.4.5 + ZSTD
{
  pkgs,
  mkGenodeQemuTest,
  zfsGenode,
}:

let
  genodeRunScript = pkgs.writeText "sculpt_zfs_test.run" ''
    create_boot_directory

    import_from_depot [depot_user]/src/[base_src] \
                      [depot_user]/src/init \
                      [depot_user]/src/libc \
                      [depot_user]/src/posix \
                      [depot_user]/src/openssl-minimal \
                      [depot_user]/src/zlib \
                      [depot_user]/src/vfs \
                      [depot_user]/src/vfs_pipe \
                      [depot_user]/src/vfs_jitterentropy \
                      [depot_user]/src/cached_fs_rom

    install_config {
    config | verbose: yes

    + parent-provides
      + service ROM
      + service LOG
      + service RM
      + service CPU
      + service PD
      + service IRQ
      + service IO_PORT
      + service IO_MEM

    + default-route
      + any-service
        + parent
        + any-child

    + default | caps: 100 | ram: 2M

    + start timer | caps: 100 | ram: 2M
      + provides | + service Timer

    + start vfs | caps: 2000 | ram: 384M
      + provides | + service File_system
      + config
      | + vfs
      | | + tar zfs-sculpt.tar
      | | + dir dev
      | |   + device | + log
      | |   + device | + null
      | |   + device | + zero
      | |   + device random  | + jitterentropy
      | |   + device urandom | + jitterentropy
      | |   + inline rtc | : 2026-12-31 00:00
      | | + dir pipe | + pipe
      | | + dir tmp  | + ram
      | + policy | label_prefix: vfs_rom | root: /
      | + default-policy | root: / | writeable: yes
      + route
        + any-service
          + parent
          + any-child

    + start vfs_rom | caps: 600 | ram: 96M
      + binary cached_fs_rom
      + provides | + service ROM
      + config
      + route
        + service File_system | + child vfs
        + any-service         | + parent

    + start /bin/zfs_sculpt | caps: 2000 | ram: 512M
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      | | + pthread | placement: single-cpu
      | + vfs | + fs
      | + arg | value: zfs_sculpt
      | + arg | value: self-test
      | + arg | value: /tmp/tank.img
      + route
        + service File_system                      | + child vfs
        + service ROM | label_suffix: .lib.so      | + parent
        + service ROM | label_last: /bin/zfs_sculpt | + child vfs_rom
        + any-service
          + parent
          + any-child

    + start /bin/vfs_zfs_test | caps: 2000 | ram: 512M
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      | | + pthread | placement: single-cpu
      | + vfs
      | | + fs
      | | + dir zfs | + zfs | vdev: /mem/vfstank | pool: vfstank | ds: vfstank/root
      | + arg | value: vfs_zfs_test
      + route
        + service File_system                       | + child vfs
        + service ROM | label_last: vfs_zfs.lib.so  | + child vfs_rom
        + service ROM | label_suffix: .lib.so       | + parent
        + service ROM | label_last: /bin/vfs_zfs_test | + child vfs_rom
        + any-service
          + parent
          + any-child
    -
    }

    build_boot_image { zfs-sculpt.tar }
  '';
in
mkGenodeQemuTest {
  name = "sculpt-zfs-test";
  runName = "sculpt_zfs_test";
  runScript = genodeRunScript;
  passMarkers = [
    "SCULPT_OPENZFS_2_4_5_TEST_PASSED"
    "SCULPT_VFS_ZFS_PLUGIN_PASSED"
    ''child "/bin/zfs_sculpt" exited with exit value 0''
    ''child "/bin/vfs_zfs_test" exited with exit value 0''
  ];
  requireInitExit = false;
  banner = "Booting Sculpt OS (base-hw) + OpenZFS 2.4.5 (ZSTD/clone/rollback + native vfs_zfs.lib.so) in QEMU...";
  ramMB = 2048;
  timeoutSeconds = 120;
  prepareBinPhase = ''
    mkdir -p "$TMPDIR/zfs-tar/bin"
    cp "${zfsGenode}/bin/zfs_sculpt" "$TMPDIR/zfs-tar/bin/zfs_sculpt"
    cp "${zfsGenode.vfsZfsLib}/bin/vfs_zfs_test" "$TMPDIR/zfs-tar/bin/vfs_zfs_test"
    cp "${zfsGenode.vfsZfsLib}/lib/vfs_zfs.lib.so" "$TMPDIR/zfs-tar/vfs_zfs.lib.so"
    chmod 0755 "$TMPDIR/zfs-tar/bin/zfs_sculpt" "$TMPDIR/zfs-tar/bin/vfs_zfs_test" "$TMPDIR/zfs-tar/vfs_zfs.lib.so"
    tar -cf "$WORK_GENODE/build/x86_64/bin/zfs-sculpt.tar" -C "$TMPDIR/zfs-tar" .
  '';
}
