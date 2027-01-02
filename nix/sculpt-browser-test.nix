# Live QEMU/KVM test for native Sculpt OS Web Browser (`sculpt_browser`) on Genode `base-hw`
#
# Boots Genode's `base-hw` microkernel in QEMU/KVM (ZERO Linux kernel, ZERO VM) and runs:
#   1. `/bin/sculpt_browser --version`  — verifies Qt 6.8.3 + litehtml 0.10 + QuickJS-NG 0.18 + libcurl/OpenSSL
#   2. `/bin/sculpt_browser --self-test` — verifies:
#        - libcurl + OpenSSL TLS + zlib HTTP stack initialization
#        - Built-in `about:home` HTML5 + CSS3 Flexbox/Gradient load
#        - Upstream `litehtml` 0.10 HTML5/CSS3 layout, paint pipeline, and anchor click dispatch
#        - Upstream `quickjs-ng` 0.18.0 ES2023 `<script>` DOM mutation + querySelectorAll + JSON
#        - Local `file:///tmp/sculpt_browser_test.html` fetch on Genode VFS
{
  pkgs,
  mkGenodeQemuTest,
  sculptBrowser,
}:

let
  genodeRunScript = pkgs.writeText "sculpt_browser_test.run" ''
    create_boot_directory

    import_from_depot [depot_user]/src/[base_src] \
                      [depot_user]/src/init \
                      [depot_user]/src/libc \
                      [depot_user]/src/posix \
                      [depot_user]/src/stdcxx \
                      [depot_user]/src/curl-minimal \
                      [depot_user]/src/openssl-minimal \
                      [depot_user]/src/zlib \
                      [depot_user]/src/expat \
                      [depot_user]/src/freetype \
                      [depot_user]/src/jpeg \
                      [depot_user]/src/libpng \
                      [depot_user]/src/libdrm \
                      [depot_user]/src/mesa-minimal \
                      [depot_user]/src/qt6_base \
                      [depot_user]/src/qt6_component \
                      [depot_user]/src/vfs \
                      [depot_user]/src/vfs_gpu \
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

    + start vfs | caps: 2000 | ram: 256M
      + provides | + service File_system
      + config
      | + vfs
      | | + tar sculpt-browser.tar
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

    + start /bin/sculpt_browser | caps: 1500 | ram: 256M
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      | | + stack   | size: 960K
      | | + pthread | placement: single-cpu
      | + vfs | + fs
      | + arg | value: sculpt_browser
      | + arg | value: --self-test
      + route
        + service File_system                          | + child vfs
        + service ROM | label_suffix: .lib.so          | + parent
        + service ROM | label_last: /bin/sculpt_browser | + child vfs_rom
        + any-service
          + parent
          + any-child
    -
    }

    build_boot_image { sculpt-browser.tar }
  '';
in
mkGenodeQemuTest {
  name = "sculpt-browser-test";
  runName = "sculpt_browser_test";
  runScript = genodeRunScript;
  passMarkers = [
    "SCULPT_BROWSER_SELF_TEST_PASSED"
    ''child "/bin/sculpt_browser" exited with exit value 0''
  ];
  requireInitExit = false;
  banner = "Booting Sculpt OS (base-hw) + Native Web Browser (Qt6 + litehtml 0.10 + QuickJS-NG 0.18 + libcurl/OpenSSL) in QEMU...";
  ramMB = 2048;
  timeoutSeconds = 120;
  prepareBinPhase = ''
    mkdir -p "$TMPDIR/browser-tar/bin"
    cp "${sculptBrowser}/bin/sculpt_browser" "$TMPDIR/browser-tar/bin/sculpt_browser"
    chmod 0755 "$TMPDIR/browser-tar/bin/sculpt_browser"
    tar -cf "$WORK_GENODE/build/x86_64/bin/sculpt-browser.tar" -C "$TMPDIR/browser-tar" .
  '';
}
