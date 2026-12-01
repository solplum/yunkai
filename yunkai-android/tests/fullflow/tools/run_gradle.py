#!/usr/bin/env python3
"""Cross-platform Gradle runner for yunkai-android run-all manifest CLI steps.
Works seamlessly across macOS, Linux, and Windows.
Auto-detects JAVA_HOME and ANDROID_HOME (sdk.dir).
"""
import os
import sys
import subprocess
from pathlib import Path

def resolve_java_home():
    current = os.environ.get("JAVA_HOME", "")
    if current and Path(current).exists():
        # Check if default java is too new (like OpenJDK 27 which breaks Gradle 8.11)
        if "openjdk@17" in current or "temurin-21" in current or "zulu-17" in current:
            return current

    candidates = [
        "/opt/homebrew/opt/openjdk@17",
        "/opt/homebrew/opt/openjdk@21",
        "/opt/homebrew/opt/openjdk",
        "/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home",
        "/Library/Java/JavaVirtualMachines/zulu-17.jdk/Contents/Home",
        r"C:\Program Files\Eclipse Adoptium\jdk-21.0.10.7-hotspot",
        r"C:\Program Files\Java\jdk-17",
        r"C:\Program Files\Java\jdk-21",
    ]
    for c in candidates:
        if Path(c).exists():
            return c
    return current

def resolve_android_sdk(android_dir: Path):
    # Check local.properties first
    lp = android_dir / "local.properties"
    if lp.exists():
        for line in lp.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = line.strip()
            if line.startswith("sdk.dir="):
                path = line.split("=", 1)[1].replace("\\:", ":").replace("\\\\", "/")
                if Path(path).exists():
                    return path

    current = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT", "")
    if current and Path(current).exists():
        return current

    home = Path.home()
    candidates = [
        home / "Library/Android/sdk",
        home / "android-sdk",
        Path("/opt/homebrew/share/android-commandlinetools"),
        Path(r"D:\Android\Sdk"),
        home / r"AppData\Local\Android\Sdk",
    ]
    for c in candidates:
        if c.exists():
            # Auto-write local.properties for Gradle
            try:
                content = f"sdk.dir={c.as_posix()}\n"
                lp.write_text(content, encoding="utf-8")
            except Exception:
                pass
            return str(c)
    return ""

def main():
    tools_dir = Path(__file__).resolve().parent
    android_dir = tools_dir.parent.parent.parent # yunkai-android
    args = sys.argv[1:]

    java_home = resolve_java_home()
    if java_home:
        os.environ["JAVA_HOME"] = java_home

    sdk_dir = resolve_android_sdk(android_dir)
    if sdk_dir:
        os.environ["ANDROID_HOME"] = sdk_dir
        os.environ["ANDROID_SDK_ROOT"] = sdk_dir

    if sys.platform == "win32":
        cmd = ["cmd", "/c", "gradlew.bat"] + args
    else:
        gradlew = android_dir / "gradlew"
        if gradlew.exists():
            try:
                gradlew.chmod(0o755)
            except Exception:
                pass
        cmd = [str(gradlew)] + args

    res = subprocess.run(cmd, cwd=str(android_dir))
    sys.exit(res.returncode)

if __name__ == "__main__":
    main()
