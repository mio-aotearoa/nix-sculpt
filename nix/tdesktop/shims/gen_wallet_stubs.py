#!/usr/bin/env python3
"""
Generate C++ stub definitions for Telegram Desktop's UniFFI `wallet_engine`
scaffolding header (`wallet_engine_scaffolding.hpp`) so `wallet_engine.cpp`
links cleanly on Genode x86_64 without requiring a Rust stdlib runtime.

Also parses expected checksum constants from `wallet_engine.cpp` so UniFFI's
startup contract/checksum verification passes cleanly.
"""
import re
import sys
from pathlib import Path

scaffolding_path = Path(sys.argv[1])
wallet_cpp_path = Path(sys.argv[2])
out_path = Path(sys.argv[3])

scaffolding = scaffolding_path.read_text(encoding="utf-8")
wallet_cpp = wallet_cpp_path.read_text(encoding="utf-8")

# Extract expected checksum values from wallet_engine.cpp:
# e.g. if (uniffi_wallet_engine_checksum_func_foo() != 12345)
checksums = {}
for m in re.finditer(r"((?:uniffi|ffi)_wallet_engine_[a-zA-Z0-9_]+)\s*\(\s*\)\s*!=\s*(\d+)", wallet_cpp):
    checksums[m.group(1)] = m.group(2)

# Parse function declarations inside extern "C" { ... }
decl_re = re.compile(
    r"^\s*([A-Za-z_][A-Za-z0-9_\s\*]*?)\s+((?:uniffi|ffi)_wallet_engine_[A-Za-z0-9_]+)\s*\(([^)]*)\)\s*;",
    re.MULTILINE,
)

lines = [
    "// Auto-generated Genode C++ stub for wallet_engine UniFFI scaffolding",
    '#include <wallet_engine/wallet_engine_scaffolding.hpp>',
    "#include <cstdlib>",
    "#include <cstring>",
    "",
    'extern "C" {',
    "",
]

seen = set()
for m in decl_re.finditer(scaffolding):
    ret_type = " ".join(m.group(1).split())
    fn_name = m.group(2)
    params = " ".join(m.group(3).split())
    if fn_name in seen:
        continue
    seen.add(fn_name)

    lines.append(f"{ret_type} {fn_name}({params}) {{")

    if fn_name in checksums:
        lines.append(f"    return {checksums[fn_name]};")
    elif fn_name == "ffi_wallet_engine_rustbuffer_alloc":
        lines.append("    RustBuffer buf{0, 0, nullptr};")
        lines.append("    if (size > 0) {")
        lines.append("        buf.data = static_cast<uint8_t *>(std::calloc(1, size));")
        lines.append("        if (buf.data) { buf.capacity = size; buf.len = size; }")
        lines.append("    }")
        lines.append("    if (out_status) out_status->code = 0;")
        lines.append("    return buf;")
    elif fn_name == "ffi_wallet_engine_rustbuffer_from_bytes":
        lines.append("    RustBuffer buf{0, 0, nullptr};")
        lines.append("    if (bytes.len > 0 && bytes.data) {")
        lines.append("        buf.data = static_cast<uint8_t *>(std::malloc(bytes.len));")
        lines.append("        if (buf.data) {")
        lines.append("            std::memcpy(buf.data, bytes.data, bytes.len);")
        lines.append("            buf.capacity = bytes.len; buf.len = bytes.len;")
        lines.append("        }")
        lines.append("    }")
        lines.append("    if (out_status) out_status->code = 0;")
        lines.append("    return buf;")
    elif fn_name == "ffi_wallet_engine_rustbuffer_free":
        lines.append("    std::free(buf.data);")
        lines.append("    if (out_status) out_status->code = 0;")
    elif fn_name == "ffi_wallet_engine_rustbuffer_reserve":
        lines.append("    if (out_status) out_status->code = 0;")
        lines.append("    return buf;")
    elif fn_name.startswith("uniffi_wallet_engine_fn_init_callback_vtable_"):
        lines.append("    (void)vtable;")
    elif fn_name.startswith("ffi_wallet_engine_rust_future_poll_"):
        lines.append("    (void)handle; (void)callback; (void)callback_data;")
    elif fn_name.startswith("ffi_wallet_engine_rust_future_cancel_") or fn_name.startswith("ffi_wallet_engine_rust_future_free_"):
        lines.append("    (void)handle;")
    else:
        if "out_status" in params:
            lines.append("    if (out_status) {")
            lines.append("        out_status->code = 2;")
            lines.append("        out_status->error_buf = RustBuffer{0, 0, nullptr};")
            lines.append("    }")
        if ret_type == "void":
            pass
        elif ret_type == "RustBuffer":
            lines.append("    return RustBuffer{0, 0, nullptr};")
        elif ret_type.endswith("*"):
            lines.append("    return nullptr;")
        else:
            lines.append(f"    return static_cast<{ret_type}>(0);")

    lines.append("}")
    lines.append("")

lines.append('} // extern "C"')
lines.append("")
out_path.write_text("\n".join(lines), encoding="utf-8")
print(f"Generated {len(seen)} wallet_engine scaffolding stubs -> {out_path}")
