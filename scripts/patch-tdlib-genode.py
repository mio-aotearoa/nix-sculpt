#!/usr/bin/env python3
"""Apply minimal Genode / Sculpt OS portability patches to TDLib."""

from pathlib import Path


def main():
    # 1. tdutils/td/utils/port/config.h: select POSIX poll() + EventFdBsd on __GENODE__
    cfg_path = Path("tdutils/td/utils/port/config.h")
    cfg = cfg_path.read_text()
    old_cfg = "#elif TD_FREEBSD || TD_OPENBSD || TD_NETBSD"
    new_cfg = (
        "#elif defined(__GENODE__)\n"
        "  #define TD_POLL_POLL 1\n"
        "  #define TD_EVENTFD_BSD 1\n"
        "#elif TD_FREEBSD || TD_OPENBSD || TD_NETBSD"
    )
    assert old_cfg in cfg, "Expected TD_FREEBSD branch in config.h"
    cfg_path.write_text(cfg.replace(old_cfg, new_cfg, 1))

    # 2. tdutils/td/utils/port/detail/EventFdBsd.h: use NativeFd + PollableFdInfo on __GENODE__
    hdr_path = Path("tdutils/td/utils/port/detail/EventFdBsd.h")
    hdr = hdr_path.read_text()
    old_members = "  SocketFd in_;\n  SocketFd out_;"
    new_members = (
        "#ifdef __GENODE__\n"
        "  NativeFd in_;\n"
        "  PollableFdInfo out_;\n"
        "#else\n"
        "  SocketFd in_;\n"
        "  SocketFd out_;\n"
        "#endif"
    )
    assert old_members in hdr, "Expected SocketFd members in EventFdBsd.h"
    hdr_path.write_text(hdr.replace(old_members, new_members, 1))

    # 3. tdutils/td/utils/port/detail/EventFdBsd.cpp: use POSIX pipe() (vfs_pipe) on __GENODE__
    cpp_path = Path("tdutils/td/utils/port/detail/EventFdBsd.cpp")
    cpp = cpp_path.read_text()
    cpp = cpp.replace("#include <sys/types.h>", "#include <sys/types.h>\n#include <unistd.h>", 1)
    genode_impl = """#ifdef __GENODE__
void EventFdBsd::init() {
  int fds[2];
  int err = ::pipe(fds);
  auto pipe_errno = errno;
  LOG_IF(FATAL, err == -1) << Status::PosixError(pipe_errno, "pipe failed");

  auto fd_read = NativeFd(fds[0]);
  auto fd_write = NativeFd(fds[1]);
  fd_read.set_is_blocking_unsafe(false).ensure();
  fd_write.set_is_blocking_unsafe(false).ensure();

  out_.set_native_fd(std::move(fd_read));
  in_ = std::move(fd_write);
}

bool EventFdBsd::empty() {
  return !in_;
}

void EventFdBsd::close() {
  in_.close();
  out_.move_as_native_fd().close();
}

Status EventFdBsd::get_pending_error() {
  return Status::OK();
}

PollableFdInfo &EventFdBsd::get_poll_info() {
  return out_;
}

void EventFdBsd::release() {
  int value = 1;
  ssize_t res = ::write(in_.fd(), &value, sizeof(value));
  if (res < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
    LOG(FATAL) << "EventFdBsd pipe write failed: " << Status::PosixError(errno, "write");
  }
}

void EventFdBsd::acquire() {
  out_.sync_with_poll();
  out_.clear_flags(PollFlags::Read());
  uint8 value[256];
  while (::read(out_.native_fd().fd(), value, sizeof(value)) > 0) {
  }
}

void EventFdBsd::wait(int timeout_ms) {
  detail::skip_eintr_timeout(
      [this](int timeout_ms) {
        pollfd fd;
        fd.fd = get_poll_info().native_fd().fd();
        fd.events = POLLIN;
        return poll(&fd, 1, timeout_ms);
      },
      timeout_ms);
}
#else
"""
    anchor = "// TODO: it is extremely non optimal on Darwin."
    end_anchor = "}  // namespace detail"
    assert anchor in cpp and end_anchor in cpp, "Expected EventFdBsd.cpp anchors"
    cpp = cpp.replace(anchor, genode_impl + anchor, 1)
    cpp = cpp.replace(end_anchor, "#endif\n\n" + end_anchor, 1)
    cpp_path.write_text(cpp)


if __name__ == "__main__":
    main()
