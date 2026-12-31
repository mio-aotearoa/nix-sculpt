#!/usr/bin/env python3
"""
Generate nix/ports-lock.nix from Genode .port descriptions.

Uses GNU Make to evaluate each .port file accurately (preserving Make variables
like VERSION, COMMON_URL, FW_REV, etc.), then emits fixed-output Nix derivations
for every .archive, .file, .git, and .sparse-git download.
"""

import argparse
import glob
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse


EVAL_PORT_MK = r"""
PORT := $(PORT_FILE)
REP_DIR := $(realpath $(dir $(PORT))/..)
include $(PORT)

_prefer = $(if $1,$1,$2)
_file_name = $(call _prefer,$(NAME($1)),$(notdir $(URL($1))))

# Include any implicit extra git downloads not listed in DOWNLOADS (e.g. mesa-minimal's generated.git)
_ALL_DOWNLOADS := $(DOWNLOADS)
ifneq ($(strip ${URL(generated)}),)
  ifeq ($(filter generated.git,$(_ALL_DOWNLOADS)),)
    _ALL_DOWNLOADS += generated.git
  endif
endif

dump:
	@echo "DOWNLOADS=$(_ALL_DOWNLOADS)"
	@$(foreach D,$(_ALL_DOWNLOADS),\
	  echo "ITEM=$(D)"; \
	  echo "  URL=$(URL($(basename $(D))))"; \
	  echo "  SHA=$(SHA($(basename $(D))))"; \
	  echo "  NAME=$(call _file_name,$(basename $(D)))"; \
	  echo "  REV=$(REV($(basename $(D))))"; \
	  echo "  SPARSE_PATH=$(SPARSE_PATH($(basename $(D))))"; \
	  echo "  DIR=$(DIR($(basename $(D))))"; \
	)
"""


def find_port_file(genode_dir: str, port_name: str) -> str:
    matches = glob.glob(f"{genode_dir}/repos/*/ports/{port_name}.port")
    if not matches:
        raise FileNotFoundError(f"Port '{port_name}' not found under {genode_dir}/repos/*/ports/")
    return matches[0]


def discover_sculpt_ports(genode_dir: str, seeds: list[tuple[str, str]]) -> list[str]:
    """Use Genode's own content_env_missing_ports.mk to discover every port needed."""
    recipes = {}
    for repo in os.listdir(f"{genode_dir}/repos"):
        rdir = f"{genode_dir}/repos/{repo}/recipes"
        if not os.path.isdir(rdir):
            continue
        for kind in ("pkg", "src", "api", "raw"):
            kdir = f"{rdir}/{kind}"
            if not os.path.isdir(kdir):
                continue
            for name in os.listdir(kdir):
                p = f"{kdir}/{name}"
                if os.path.isdir(p):
                    recipes[(kind, name)] = (f"{genode_dir}/repos/{repo}", p)

    seen = set()
    queue = list(seeds)
    while queue:
        item = queue.pop(0)
        if item in seen:
            continue
        seen.add(item)
        if item not in recipes:
            continue
        _, p = recipes[item]
        for fname, default_kind in (("archives", None), ("used_apis", "api")):
            fp = f"{p}/{fname}"
            if os.path.isfile(fp):
                for line in open(fp):
                    line = line.strip()
                    if not line or line.startswith("#"):
                        continue
                    if default_kind:
                        queue.append((default_kind, line))
                    else:
                        parts = line.split("/")
                        if len(parts) >= 3:
                            queue.append((parts[1], parts[2]))

    with tempfile.TemporaryDirectory() as tmp:
        mp_file = f"{tmp}/missing_ports"
        open(mp_file, "w").close()
        for kind, name in sorted(seen):
            if kind == "pkg":
                continue
            rep_dir, p = recipes[(kind, name)]
            cmk = f"{p}/content.mk"
            if not os.path.isfile(cmk):
                continue
            subprocess.run(
                [
                    "make",
                    "--quiet",
                    "-f",
                    f"{genode_dir}/tool/depot/mk/content_env_missing_ports.mk",
                    f"GENODE_DIR={genode_dir}",
                    f"CONTRIB_DIR={tmp}/empty_contrib",
                    f"CONTENT_MK={cmk}",
                    f"REP_DIR={rep_dir}",
                    f"MISSING_PORTS_FILE={mp_file}",
                ],
                check=True,
            )
        ports = set(l.strip() for l in open(mp_file) if l.strip())
    return sorted(ports)


def eval_port(port_file: str) -> list[dict]:
    with tempfile.NamedTemporaryFile("w", suffix=".mk", delete=False) as f:
        f.write(EVAL_PORT_MK)
        mk_path = f.name
    try:
        res = subprocess.run(
            ["make", "--no-print-directory", "-f", mk_path, f"PORT_FILE={port_file}", "dump"],
            capture_output=True,
            text=True,
            check=True,
        )
    finally:
        os.unlink(mk_path)

    items = []
    cur = None
    for line in res.stdout.splitlines():
        if line.startswith("ITEM="):
            if cur:
                items.append(cur)
            raw_item = line[len("ITEM="):].strip()
            name, kind = raw_item.rsplit(".", 1)
            cur = {"item": raw_item, "id": name, "kind": kind}
        elif cur and "=" in line:
            k, v = line.strip().split("=", 1)
            cur[k.lower()] = v.strip()
    if cur:
        items.append(cur)
    return items


def resolve_git_rev(url: str, rev: str) -> str:
    if len(rev) == 40 and all(c in "0123456789abcdefABCDEF" for c in rev):
        return rev
    out = subprocess.check_output(["git", "ls-remote", url, rev], text=True).strip()
    if not out:
        out = subprocess.check_output(
            ["git", "ls-remote", url, f"refs/tags/{rev}^{{}}", f"refs/tags/{rev}", f"refs/heads/{rev}"],
            text=True,
        ).strip()
    lines = [l.split("\t")[0] for l in out.splitlines() if l.strip()]
    if not lines:
        raise RuntimeError(f"Could not resolve git rev '{rev}' for {url}")
    # Prefer dereferenced tag commit if present
    return lines[-1]


def prefetch_git_sri(url: str, rev: str, sparse_path: str = "", orig_rev: str = "") -> str:
    """Clone (optionally sparse) into a temp dir without .git and compute Nix NAR sha256 SRI."""
    with tempfile.TemporaryDirectory() as tmp:
        repo_dir = f"{tmp}/repo"
        if sparse_path:
            sparse_sane = sparse_path.lstrip("/")
            subprocess.run(
                ["git", "clone", "--depth", "1", "--filter=blob:none", "--sparse", url, repo_dir],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                ["git", "-C", repo_dir, "sparse-checkout", "set", sparse_sane],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                ["git", "-C", repo_dir, "fetch", "--depth", "1", "origin", rev],
                check=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                ["git", "-C", repo_dir, "checkout", "-q", rev],
                check=True,
            )
        else:
            subprocess.run(
                ["git", "init", "-q", repo_dir],
                check=True,
            )
            subprocess.run(
                ["git", "-C", repo_dir, "remote", "add", "origin", url],
                check=True,
            )
            fetch_res = subprocess.run(
                ["git", "-C", repo_dir, "-c", "http.version=HTTP/1.1", "fetch", "--depth", "1", "origin", rev],
                check=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if fetch_res.returncode != 0 and orig_rev:
                subprocess.run(
                    ["git", "-C", repo_dir, "-c", "http.version=HTTP/1.1", "fetch", "--depth", "1", "origin", orig_rev],
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
                subprocess.run(["git", "-C", repo_dir, "checkout", "-q", rev], check=True)
            else:
                fetch_res.check_returncode()
                subprocess.run(
                    ["git", "-C", repo_dir, "checkout", "-q", "FETCH_HEAD"],
                    check=True,
                )
        subprocess.run(["rm", "-rf", f"{repo_dir}/.git"], check=True)
        sri = subprocess.check_output(
            ["nix", "hash", "path", "--type", "sha256", "--sri", repo_dir],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        return sri


def nix_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--genode-dir", required=True, help="Path to Genode source tree")
    ap.add_argument("--output", default="nix/ports-lock.nix", help="Output Nix lockfile path")
    ap.add_argument(
        "--extra-ports",
        nargs="*",
        default=["grub2", "stdcxx"],
        help="Extra ports to include beyond Sculpt depot dependencies",
    )
    ap.add_argument(
        "--desktop-pkgs",
        nargs="*",
        default=[
            "themed_wm",
            "sticks_blue_backdrop",
            "system_shell",
            "recall_fs",
            "font",
            "black_hole",
            "clipboard",
            "cpu_load_display",
            "screenshot_trigger",
            "touch_keyboard",
            "file_vault",
            "bsd_audio",
            "record_play_mixer",
            "acpica",
            "system_clock-pc",
            "pc_i2c_hid",
            "wireguard",
            "nic_router-nat",
            "nano3d",
            "pdf_view",
            "top",
            "mesa_gpu-cpu",
            "mesa_gpu-intel",
            "mesa_gears",
            "qt6_textedit",
            "vbox7",
        ],
        help="Desktop pkg recipes whose transitive ports should be included in the lockfile",
    )
    args = ap.parse_args()

    seeds = [
        ("pkg", "sculpt"),
        ("pkg", "sculpt_drivers-pc"),
        ("src", "base-hw-pc"),
    ] + [("pkg", p) for p in args.desktop_pkgs]
    ports = sorted(set(discover_sculpt_ports(args.genode_dir, seeds)) | set(args.extra_ports))
    print(f"Discovered {len(ports)} ports: {', '.join(ports)}", file=sys.stderr)

    files = {}  # cache_name -> entry
    gits = {}   # cache_key -> entry

    for port_name in ports:
        pf = find_port_file(args.genode_dir, port_name)
        items = eval_port(pf)
        for it in items:
            kind = it["kind"]
            url = it["url"]
            if kind in ("archive", "file"):
                sha = it["sha"]
                name = os.path.basename(it["name"] or urlparse(url).path)
                cache_name = f"{sha}_{name}"
                files[cache_name] = {
                    "port": port_name,
                    "url": url,
                    "sha256": sha,
                    "name": name,
                    "cacheName": cache_name,
                }
            elif kind in ("git", "sparse-git"):
                orig_rev = it["rev"]
                sparse_path = it.get("sparse_path", "").lstrip("/")
                resolved_rev = resolve_git_rev(url, orig_rev)
                # Stable cache key matching patched install.mk
                safe_sparse = sparse_path.replace("/", "_") if sparse_path else "full"
                cache_key = f"{port_name}_{it['id']}_{orig_rev}_{safe_sparse}"
                if cache_key not in gits:
                    print(f"Prefetching {kind} for {port_name}/{it['id']} ({url} @ {resolved_rev} sparse='{sparse_path}')...", file=sys.stderr)
                    sri = prefetch_git_sri(url, resolved_rev, sparse_path, orig_rev)
                    gits[cache_key] = {
                        "port": port_name,
                        "id": it["id"],
                        "kind": kind,
                        "url": url,
                        "origRev": orig_rev,
                        "rev": resolved_rev,
                        "sparsePath": sparse_path,
                        "hash": sri,
                        "cacheKey": cache_key,
                    }
            else:
                raise RuntimeError(f"Unsupported download kind '{kind}' in port '{port_name}': {it}")

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)

    lines = [
        "# Auto-generated by scripts/gen-ports-lock.py — do not edit by hand.",
        "{ pkgs }:",
        "",
        "{",
        "  ports = [",
    ]
    for p in ports:
        lines.append(f'    "{nix_escape(p)}"')
    lines += [
        "  ];",
        "",
        "  files = [",
    ]
    for key in sorted(files):
        e = files[key]
        lines += [
            "    {",
            f'      port = "{nix_escape(e["port"])}";',
            f'      cacheName = "{nix_escape(e["cacheName"])}";',
            "      src = pkgs.fetchurl {",
            f'        name = "{nix_escape(e["name"])}";',
            f'        url = "{nix_escape(e["url"])}";',
            f'        sha256 = "{nix_escape(e["sha256"])}";',
            "      };",
            "    }",
        ]
    lines += [
        "  ];",
        "",
        "  gits = [",
    ]
    for key in sorted(gits):
        e = gits[key]
        lines += [
            "    {",
            f'      port = "{nix_escape(e["port"])}";',
            f'      id = "{nix_escape(e["id"])}";',
            f'      kind = "{nix_escape(e["kind"])}";',
            f'      origRev = "{nix_escape(e["origRev"])}";',
            f'      sparsePath = "{nix_escape(e["sparsePath"])}";',
            f'      cacheKey = "{nix_escape(e["cacheKey"])}";',
            "      src = pkgs.fetchgit {",
            f'        url = "{nix_escape(e["url"])}";',
            f'        rev = "{nix_escape(e["rev"])}";',
            f'        hash = "{nix_escape(e["hash"])}";',
        ]
        if e["sparsePath"]:
            lines.append(f'        sparseCheckout = [ "{nix_escape(e["sparsePath"])}" ];')
        lines += [
            "      };",
            "    }",
        ]
    lines += [
        "  ];",
        "}",
        "",
    ]

    out_path.write_text("\n".join(lines))
    # Format with nixfmt if available on PATH
    if subprocess.run(["which", "nixfmt"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        subprocess.run(["nixfmt", str(out_path)], check=True)
    print(f"Wrote {out_path} ({len(ports)} ports, {len(files)} files, {len(gits)} git repos).", file=sys.stderr)


if __name__ == "__main__":
    main()
