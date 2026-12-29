"""Build an offline ZIP from a fixed list. Include no state or machine backups."""
import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parents[1]
NAME = "9950X3D-Scheduler-v1.0.0-beta.1"
FILES = [
    "README.md", "rules.json", "一键启用.cmd", "切回日常.cmd", "检查状态.cmd",
    "一键回滚.cmd", "可选微调.cmd", "src/Start.ps1", "src/Platform.ps1",
    "src/Controller.ps1", "src/Engine.cs", "src/Profile.ps1", "src/Extras.ps1",
]


def package():
    target = ROOT / (NAME + ".zip")
    with zipfile.ZipFile(target, "w") as bundle:
        for path in FILES:
            data = (ROOT / path).read_bytes().replace(b"\r\n", b"\n")
            if path.endswith((".cmd", ".ps1")):
                data = data.replace(b"\n", b"\r\n")
            if path.endswith(".ps1") and not data.startswith(b"\xef\xbb\xbf"):
                raise ValueError("Missing UTF-8 BOM: " + path)
            if path.endswith(".cmd"):
                data.decode("ascii")
            info = zipfile.ZipInfo(NAME + "/" + path, date_time=(2026, 1, 1, 0, 0, 0))
            info.create_system = 0
            info.external_attr = 0x20
            bundle.writestr(info, data, compress_type=zipfile.ZIP_STORED)
    with zipfile.ZipFile(target) as bundle:
        assert bundle.testzip() is None
        assert bundle.namelist() == [NAME + "/" + path for path in FILES]
    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    (ROOT / (target.name + ".sha256")).write_bytes(f"{digest}  {target.name}\n".encode("ascii"))
    print(f"PASS: checked {len(FILES)} files, SHA-256 {digest}")


if __name__ == "__main__":
    package()
