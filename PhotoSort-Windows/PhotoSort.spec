# -*- mode: python ; coding: utf-8 -*-
import os
import importlib.util
from pathlib import Path

spec_dir = Path(os.path.abspath(SPECPATH))
mode = os.environ.get("PHOTOSORT_MODE", "onedir").strip().lower()
app_name = os.environ.get("PHOTOSORT_NAME", "PhotoSort").strip() or "PhotoSort"

datas = []
for rel, dest in [
    ("assets/PhotoSort.ico", "assets"),
    ("certs/PhotoSort-LocalCert.cer", "certs"),
    ("certs/Install-Certificate.cmd", "certs"),
    ("certs/Uninstall-Certificate.cmd", "certs"),
    ("Force-Uninstall-PhotoSort.bat", "."),
]:
    full = spec_dir / rel
    if full.exists():
        datas.append((str(full), dest))

hiddenimports = ["pillow_heif", "send2trash"]
if importlib.util.find_spec("rawpy") is not None:
    hiddenimports.append("rawpy")

icon_path = spec_dir / "assets" / "PhotoSort.ico"
version_path = spec_dir / "version_info.txt"

a = Analysis(
    [str(spec_dir / "photosort_win.py")],
    pathex=[str(spec_dir)],
    binaries=[],
    datas=datas,
    hiddenimports=hiddenimports,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[],
    noarchive=False,
    optimize=0,
)
pyz = PYZ(a.pure)

if mode == "onefile":
    exe = EXE(
        pyz,
        a.scripts,
        a.binaries,
        a.datas,
        [],
        name=app_name,
        debug=False,
        bootloader_ignore_signals=False,
        strip=False,
        upx=False,
        upx_exclude=[],
        runtime_tmpdir=None,
        console=False,
        disable_windowed_traceback=False,
        argv_emulation=False,
        target_arch=None,
        codesign_identity=None,
        entitlements_file=None,
        icon=str(icon_path) if icon_path.exists() else None,
        version=str(version_path) if version_path.exists() else None,
    )
else:
    exe = EXE(
        pyz,
        a.scripts,
        [],
        exclude_binaries=True,
        name=app_name,
        debug=False,
        bootloader_ignore_signals=False,
        strip=False,
        upx=False,
        console=False,
        disable_windowed_traceback=False,
        argv_emulation=False,
        target_arch=None,
        codesign_identity=None,
        entitlements_file=None,
        icon=str(icon_path) if icon_path.exists() else None,
        version=str(version_path) if version_path.exists() else None,
    )
    coll = COLLECT(
        exe,
        a.binaries,
        a.datas,
        strip=False,
        upx=False,
        upx_exclude=[],
        name=app_name,
    )
