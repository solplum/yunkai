#!/usr/bin/env python3
"""Cross-platform runner for yunkai-harmony run-all manifest CLI steps.
Works seamlessly across macOS, Linux, and Windows.
Auto-locates hdc and hvigorw across standard DevEco Studio installation paths.
"""
import os
import sys
import shutil
import subprocess
from pathlib import Path

def resolve_hdc():
    env_hdc = os.environ.get("HDC") or os.environ.get("HDC_PATH")
    if env_hdc and Path(env_hdc).exists():
        return env_hdc

    which_hdc = shutil.which("hdc")
    if which_hdc:
        return which_hdc

    home = Path.home()
    candidates = [
        Path("/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"),
        home / "Library/Huawei/Sdk/openharmony/toolchains/hdc",
        Path(r"D:\Huawei\DevEcoStudio\sdk\default\openharmony\toolchains\hdc.exe"),
        Path(r"C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"),
    ]
    for c in candidates:
        if c.exists():
            return str(c)
    return "hdc"

def resolve_hvigor():
    env_hvigor = os.environ.get("HVIGOR_PATH") or os.environ.get("HVIGORW")
    if env_hvigor and Path(env_hvigor).exists():
        return env_hvigor

    which_hvigorw = shutil.which("hvigorw")
    if which_hvigorw:
        return which_hvigorw

    home = Path.home()
    candidates = [
        Path("/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw.js"),
        home / "Library/Huawei/Sdk/tools/hvigor/bin/hvigorw.js",
        Path(r"D:\Huawei\DevEcoStudio\tools\hvigor\bin\hvigorw.js"),
        Path(r"C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"),
    ]
    for c in candidates:
        if c.exists():
            return str(c)
    return ""

def main():
    if len(sys.argv) < 2:
        print("Usage: python run_harmony.py [hdc|hvigor] [args...]")
        sys.exit(1)

    subcmd = sys.argv[1]
    args = sys.argv[2:]
    proj_dir = Path(__file__).resolve().parent.parent.parent # yunkai-harmony

    if subcmd == "hdc":
        hdc = resolve_hdc()
        cmd = [hdc] + args
        try:
            res = subprocess.run(cmd, cwd=str(proj_dir))
            sys.exit(res.returncode)
        except FileNotFoundError:
            print(f"[hdc not found] 请配置 HDC 环境变量或安装 DevEco Studio（当前查找路径: {hdc}）")
            sys.exit(127)

    elif subcmd == "hvigor":
        hvigor = resolve_hvigor()
        node = shutil.which("node") or "node"
        if hvigor.endswith(".js"):
            cmd = [node, hvigor] + args
        elif hvigor:
            cmd = [hvigor] + args
        else:
            print("[hvigor not found] 未找到 hvigorw.js。请配置 HVIGOR_PATH 环境变量或安装 DevEco Studio")
            sys.exit(127)

        try:
            res = subprocess.run(cmd, cwd=str(proj_dir))
            sys.exit(res.returncode)
        except FileNotFoundError:
            print(f"[node or hvigor not found] 命令执行失败: {cmd}")
            sys.exit(127)
    else:
        print(f"Unknown subcmd: {subcmd}")
        sys.exit(1)

if __name__ == "__main__":
    main()
