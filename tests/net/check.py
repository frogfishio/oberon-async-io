"""Exercise AsyncIO.Net through real Linux loopback sockets."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compiler", type=Path)
    parser.add_argument("--host", nargs="?", const=True, help="Use compiler-provided Host modules")
    args = parser.parse_args()
    tools = Path(__file__).resolve().parents[3] / "oberon-ecosystem/toolchain"
    if not args.compiler:
        subprocess.run([tools, "verify-stdlib"], check=True)
        args.compiler = Path(subprocess.check_output([tools, "compiler"], text=True).strip())
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        compiler = work / "oberon"
        shutil.copy2(args.compiler, compiler)
        print("Compiler SHA-256", hashlib.sha256(compiler.read_bytes()).hexdigest(), flush=True)
        for package in (root, root.parent / "oberon-stdlib", root.parent / "oberon-async", root.parent / "oberon-reactor",
                        root.parent / "oberon-workers", root / "tests/net"):
            dest = work / package.name
            shutil.copytree(package / "src", dest / "src")
            for name in ("gritpack.toml", "README.md", "FILES.md"):
                if (package / name).is_file():
                    shutil.copy2(package / name, dest)
        subprocess.run(["gritpack", "workspace", "init"], cwd=work, check=True)
        for label, flags in (("debug", []), ("optimized", ["-O"])):
            app = work / "net-check"
            subprocess.run([compiler, "build", ".", "--heap-stats", *flags, "-o", app], cwd=work, check=True)
            subprocess.run([app], cwd=work, check=True, timeout=30)
            print(f"{label} loopback passed", flush=True)


if __name__ == "__main__":
    main()
