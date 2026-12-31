#!/usr/bin/env python3
"""Apply minimal Genode / Sculpt OS portability patches to upstream Nix 2.35."""

from pathlib import Path


def replace_once(rel_path: str, old: str, new: str) -> None:
    p = Path(rel_path)
    text = p.read_text()
    assert old in text, f"Expected pattern not found in {rel_path}:\n{old}"
    p.write_text(text.replace(old, new, 1))


def main():
    # 1. Allow Genode's curl-minimal 8.7.1 in libstore/meson.build
    replace_once("src/libstore/meson.build", ">= 8.17.0", ">= 8.7.0")

    # 2. Use pkg-config for header-only toml11 (avoids cross-CMake lookup)
    replace_once("src/libexpr/meson.build", "method : 'cmake'", "method : 'pkg-config'")

    # 3. libarchive 3.3.2 on Genode lacks ARCHIVE_FILTER_ZSTD and
    #    archive_read_support_filter_by_code; fall back to archive_read_support_filter_all.
    replace_once(
        "src/libutil/tarfile.cc",
        "    case CompressionAlgo::zstd:\n        return ARCHIVE_FILTER_ZSTD;",
        "    case CompressionAlgo::zstd:\n#ifdef ARCHIVE_FILTER_ZSTD\n        return ARCHIVE_FILTER_ZSTD;\n#else\n        return ARCHIVE_FILTER_NONE;\n#endif",
    )
    replace_once(
        "src/libutil/tarfile.cc",
        """    if (!compressionMethod) {
        /* Can't fail and always returns ARCHIVE_OK. Doesn't warn if some filters
           would require calling an external program. */
        archive_read_support_filter_all(archive);
    } else {
        int compressionCode = compressionAlgoToFilterCode(*compressionMethod);
        /* Will warn if enabling some algorithm requires calling an external program. */
        check(
            archive_read_support_filter_by_code(archive, compressionCode),
            "enabling libarchive decompression filter (%s)",
            /*warningsAreFatal=*/false);
    }""",
        """#ifdef __GENODE__
    (void) compressionMethod;
    archive_read_support_filter_all(archive);
#else
    if (!compressionMethod) {
        /* Can't fail and always returns ARCHIVE_OK. Doesn't warn if some filters
           would require calling an external program. */
        archive_read_support_filter_all(archive);
    } else {
        int compressionCode = compressionAlgoToFilterCode(*compressionMethod);
        /* Will warn if enabling some algorithm requires calling an external program. */
        check(
            archive_read_support_filter_by_code(archive, compressionCode),
            "enabling libarchive decompression filter (%s)",
            /*warningsAreFatal=*/false);
    }
#endif""",
    )

    # 4. Genode libc (FreeBSD 12 base) provides ptsname(), not ptsname_r()
    replace_once(
        "src/libutil/terminal.cc",
        "#  ifdef __APPLE__",
        "#  if defined(__APPLE__) || defined(__GENODE__)",
    )

    # 5. Genode libc does not have FreeBSD 13's close_range(2); use standard POSIX loop
    fd_path = Path("src/libutil/unix/file-descriptor.cc")
    fd_text = fd_path.read_text()
    fd_text = fd_text.replace(
        "#if defined(__linux__) || defined(__FreeBSD__)",
        "#if defined(__linux__) || (defined(__FreeBSD__) && !defined(__GENODE__))",
    )
    fd_path.write_text(fd_text)

    # 6. Genode libc does not have FreeBSD 13's O_RESOLVE_BENEATH flag
    replace_once(
        "src/libutil/unix/file-system-at.cc",
        "#ifdef __FreeBSD__\n                | O_RESOLVE_BENEATH",
        "#if defined(__FreeBSD__) && !defined(__GENODE__)\n                | O_RESOLVE_BENEATH",
    )

    # 7. Genode does not have FreeBSD jails in derivation-builder / local-settings
    for rel in (
        "src/libstore/unix/build/derivation-builder.cc",
        "src/libstore/include/nix/store/local-settings.hh",
    ):
        p = Path(rel)
        t = p.read_text()
        t = t.replace("#ifdef __FreeBSD__", "#if defined(__FreeBSD__) && !defined(__GENODE__)")
        t = t.replace("#elif defined(__FreeBSD__)", "#elif defined(__FreeBSD__) && !defined(__GENODE__)")
        t = t.replace(
            "#if defined(__linux__) || defined(__FreeBSD__)",
            "#if defined(__linux__) || (defined(__FreeBSD__) && !defined(__GENODE__))",
        )
        p.write_text(t)

    # 8. Genode enforces strict capability-based RAM quotas without virtual memory overcommit
    replace_once(
        "src/libutil/bump-memory-resource.cc",
        """static bool canOvercommit(std::size_t reserveSize)
{
    /* Don't bother with 32 bit address space. */""",
        """static bool canOvercommit(std::size_t reserveSize)
{
#ifdef __GENODE__
    return false;
#endif
    /* Don't bother with 32 bit address space. */""",
    )

    # 9. Genode VFS does not support MAP_SHARED mmap for SQLite WAL -shm files, and Sculpt
    #    has no external bzip2 binary in PATH; default use-sqlite-wal=false & compress-build-log=false.
    replace_once(
        "src/libstore/include/nix/store/globals.hh",
        'Setting<bool> useSQLiteWAL{this, !isWSL1(), "use-sqlite-wal", "Whether SQLite should use WAL mode."};',
        """#ifdef __GENODE__
    Setting<bool> useSQLiteWAL{this, false, "use-sqlite-wal", "Whether SQLite should use WAL mode."};
#else
    Setting<bool> useSQLiteWAL{this, !isWSL1(), "use-sqlite-wal", "Whether SQLite should use WAL mode."};
#endif""",
    )
    replace_once(
        "src/libstore/include/nix/store/globals.hh",
        """    Setting<bool> compressLog{
        this,
        true,
        "compress-build-log",""",
        """    Setting<bool> compressLog{
        this,
#ifdef __GENODE__
        false,
#else
        true,
#endif
        "compress-build-log",""",
    )

    # 9b. Genode posix.lib.so does not support cross-process kill(2); reap child directly via wait()
    replace_once(
        "src/libutil/unix/processes.cc",
        """int Pid::kill(bool allowInterrupts)
{
    assert(pid != -1);""",
        """int Pid::kill(bool allowInterrupts)
{
    assert(pid != -1);
#ifdef __GENODE__
    return wait(allowInterrupts);
#endif""",
    )

    # 10. Genode libc does not implement sigwait(2); make startSignalHandlerThread a no-op
    replace_once(
        "src/libutil/unix/signals.cc",
        """void unix::startSignalHandlerThread()
{
    updateWindowSize();""",
        """void unix::startSignalHandlerThread()
{
#ifdef __GENODE__
    return;
#endif
    updateWindowSize();""",
    )

    # 11. Genode base-hw locates Thread::myself() via RSP stack-area masking, so Boost.Context
    #     heap-allocated coroutine stacks corrupt Thread::myself() on any Genode RPC. Implement
    #     sourceToSink / sinkToSource synchronously on the caller's real Genode thread stack.
    replace_once(
        "src/libutil/serialise.cc",
        """std::unique_ptr<FinishSink> sourceToSink(fun<void(Source &)> reader)
{""",
        """#ifdef __GENODE__
std::unique_ptr<FinishSink> sourceToSink(fun<void(Source &)> reader)
{
    struct GenodeSourceToSink : FinishSink
    {
        fun<void(Source &)> reader;
        std::string buf;

        GenodeSourceToSink(fun<void(Source &)> reader)
            : reader(reader)
        {
        }

        void operator()(std::string_view in) override
        {
            buf.append(in);
        }

        void finish() override
        {
            StringSource source(buf);
            reader(source);
        }
    };

    return std::make_unique<GenodeSourceToSink>(reader);
}

std::unique_ptr<Source> sinkToSource(fun<void(Sink &)> writer, fun<void()> eof)
{
    struct GenodeSinkToSource : Source
    {
        fun<void(Sink &)> writer;
        fun<void()> eof;
        bool filled = false;
        std::string buf;
        size_t pos = 0;

        GenodeSinkToSource(fun<void(Sink &)> writer, fun<void()> eof)
            : writer(writer)
            , eof(eof)
        {
        }

        size_t read(char * data, size_t len) override
        {
            if (!filled) {
                filled = true;
                StringSink sink;
                writer(sink);
                buf = std::move(sink.s);
            }

            if (pos >= buf.size()) {
                eof();
                unreachable();
            }

            size_t n = std::min(len, buf.size() - pos);
            std::memcpy(data, buf.data() + pos, n);
            pos += n;
            return n;
        }
    };

    return std::make_unique<GenodeSinkToSource>(writer, eof);
}
#else
std::unique_ptr<FinishSink> sourceToSink(fun<void(Source &)> reader)
{""",
    )
    replace_once(
        "src/libutil/serialise.cc",
        """    return std::make_unique<SinkToSource>(writer, eof);
}

void writePadding(size_t len, Sink & sink)""",
        """    return std::make_unique<SinkToSource>(writer, eof);
}
#endif

void writePadding(size_t len, Sink & sink)""",
    )

    # 12. Use a POSIX pipe (vfs_pipe) instead of /dev/ptmx PTY for derivation builder output on Genode
    replace_once(
        "src/libstore/include/nix/store/build/derivation-builder.hh",
        "    AutoCloseFD builderOut;",
        """    AutoCloseFD builderOut;
#ifdef __GENODE__
    AutoCloseFD genodeBuilderWriteSide;
#endif""",
    )
    replace_once(
        "src/libstore/unix/build/derivation-builder.cc",
        """    /* Create a pseudoterminal to get the output of the builder. */
    builderOut = posix_openpt(O_RDWR | O_NOCTTY);
    if (!builderOut)
        throw SysError("opening pseudoterminal master");

    std::string slaveName = getPtsName(builderOut.get());

    if (buildUser) {
        chmod(slaveName, 0600);

        chown(slaveName, buildUser->getUID(), 0);
    }
#ifdef __APPLE__
    else {
        if (grantpt(builderOut.get()))
            throw SysError("granting access to pseudoterminal slave");
    }
#endif

    if (unlockpt(builderOut.get()))
        throw SysError("unlocking pseudoterminal");

    buildResult.startTime = time(nullptr);

    /* Start a child process to build the derivation. */
    startChild();""",
        """#ifdef __GENODE__
    {
        int fds[2];
        if (pipe(fds) == -1)
            throw SysError("creating builder output pipe");
        builderOut = fds[0];
        genodeBuilderWriteSide = fds[1];
    }
    buildResult.startTime = time(nullptr);
    startChild();
    genodeBuilderWriteSide.close();
#else
    /* Create a pseudoterminal to get the output of the builder. */
    builderOut = posix_openpt(O_RDWR | O_NOCTTY);
    if (!builderOut)
        throw SysError("opening pseudoterminal master");

    std::string slaveName = getPtsName(builderOut.get());

    if (buildUser) {
        chmod(slaveName, 0600);

        chown(slaveName, buildUser->getUID(), 0);
    }
#ifdef __APPLE__
    else {
        if (grantpt(builderOut.get()))
            throw SysError("granting access to pseudoterminal slave");
    }
#endif

    if (unlockpt(builderOut.get()))
        throw SysError("unlocking pseudoterminal");

    buildResult.startTime = time(nullptr);

    /* Start a child process to build the derivation. */
    startChild();
#endif""",
    )
    replace_once(
        "src/libstore/unix/build/derivation-builder.cc",
        """void DerivationBuilderImpl::startChild()
{
    RunChildArgs args{
#if NIX_WITH_AWS_AUTH
        .awsCredentials = preResolveAwsCredentials(),
#endif
    };

    pid = startProcess([this, args = std::move(args)]() {
        openSlave();
        runChild(std::move(args));
    });
}""",
        """void DerivationBuilderImpl::startChild()
{
#ifdef __GENODE__
    /* Genode's fork() does not clone ld.lib.so's internal __emutls table, so perform
       all C++ / thread_local preparation in the parent and only run async-signal-safe
       POSIX syscalls between fork() and execve() in the child. */
    std::vector<std::string> argStorage;
    argStorage.push_back(std::string(baseNameOf(drv.builder)));
    for (auto & i : drv.args)
        argStorage.push_back(rewriteStrings(i, inputRewrites));
    std::vector<char *> argvPtrs;
    argvPtrs.reserve(argStorage.size() + 1);
    for (auto & s : argStorage)
        argvPtrs.push_back(s.data());
    argvPtrs.push_back(nullptr);

    std::vector<std::string> envStorage;
    envStorage.reserve(env.size());
    for (auto & i : env)
        envStorage.push_back(rewriteStrings(i.first + "=" + i.second, inputRewrites));
    std::vector<char *> envpPtrs;
    envpPtrs.reserve(envStorage.size() + 1);
    for (auto & s : envStorage)
        envpPtrs.push_back(s.data());
    envpPtrs.push_back(nullptr);

    std::string builderPath = drv.builder;
    std::string workDir = tmpDirInSandbox().string();
    int readFd = builderOut.get();
    int writeFd = genodeBuilderWriteSide.get();

    pid_t childPid = ::fork();
    if (childPid == -1)
        throw SysError("forking derivation builder");
    if (childPid == 0) {
        ::close(readFd);
        ::dup2(writeFd, STDERR_FILENO);
        ::dup2(STDERR_FILENO, STDOUT_FILENO);
        if (writeFd > 2)
            ::close(writeFd);
        int devNull = ::open("/dev/null", O_RDWR);
        if (devNull >= 0) {
            ::dup2(devNull, STDIN_FILENO);
            if (devNull > 2)
                ::close(devNull);
        }
        if (::chdir(workDir.c_str()) != 0)
            ::_exit(126);
        static const char ready[] = "\\2\\n";
        (void) ::write(STDERR_FILENO, ready, sizeof(ready) - 1);
        ::execve(builderPath.c_str(), argvPtrs.data(), envpPtrs.data());
        ::_exit(127);
    }
    pid = childPid;
    return;
#else
    RunChildArgs args{
#if NIX_WITH_AWS_AUTH
        .awsCredentials = preResolveAwsCredentials(),
#endif
    };

    pid = startProcess([this, args = std::move(args)]() {
        openSlave();
        runChild(std::move(args));
    });
#endif
}""",
    )

    replace_once(
        "src/libstore/unix/build/derivation-builder.cc",
        "    pid.setSeparatePG(true);",
        """#ifndef __GENODE__
    pid.setSeparatePG(true);
#endif""",
    )

    replace_once(
        "src/libstore/unix/build/derivation-builder.cc",
        """void DerivationBuilderImpl::openSlave()
{
    std::string slaveName = getPtsName(builderOut.get());""",
        """void DerivationBuilderImpl::openSlave()
{
#ifdef __GENODE__
    builderOut.close();
    if (dup2(genodeBuilderWriteSide.get(), STDERR_FILENO) == -1)
        throw SysError("cannot pipe standard error into builder pipe");
    genodeBuilderWriteSide.close();
    return;
#endif
    std::string slaveName = getPtsName(builderOut.get());""",
    )

    # 12. Provide Genode POSIX/capability-VFS compat shims and disable _Unwind_Backtrace
    #     stacktrace collection in crash-handler on __GENODE__.
    compat_cc = Path("src/nix/genode-posix-compat.cc")
    compat_cc.write_text("""#include <cerrno>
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
""")
    replace_once(
        "src/nix/meson.build",
        "  'add-to-store.cc',",
        "  'genode-posix-compat.cc',\n  'add-to-store.cc',",
    )

    crash_path = Path("src/nix/crash-handler.cc")
    crash_text = crash_path.read_text()
    crash_path.write_text("#ifdef __GENODE__\n#define BOOST_STACKTRACE_USE_NOOP 1\n#endif\n" + crash_text)


if __name__ == "__main__":
    main()
