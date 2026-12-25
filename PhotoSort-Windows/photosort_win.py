#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
PhotoSort для Windows (PySide6 / Qt6)
Швидкий відбір, рейтинги (XMP), поворот, плавний зум у точку курсора,
експорт/конвертація та швидке переміщення/копіювання фото й відео.
"""

from __future__ import annotations

import os
import re
import sys
import json
import time
import ctypes
import shutil
import string
import platform
import subprocess
from io import BytesIO
from pathlib import Path
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple
from xml.etree import ElementTree as ET

from PySide6.QtCore import (
    Qt, QSize, QRectF, QPointF, QRunnable, QThreadPool, QObject, Signal, QUrl, QMimeData, QSettings
)
from PySide6.QtGui import (
    QGuiApplication, QPixmap, QImage, QIcon, QColor, QPainter, QPen, QFont,
    QAction, QKeySequence, QShortcut, QDrag, QWheelEvent
)
from PySide6.QtWidgets import (
    QApplication, QMainWindow, QWidget, QVBoxLayout, QHBoxLayout, QSplitter,
    QTreeWidget, QTreeWidgetItem, QListWidget, QListWidgetItem, QLabel, QPushButton,
    QToolBar, QLineEdit, QSlider, QComboBox, QProgressBar, QFileDialog, QMessageBox,
    QDialog, QDialogButtonBox, QCheckBox, QMenu, QStackedWidget, QGraphicsView,
    QGraphicsScene, QGraphicsPixmapItem, QFrame, QSpinBox, QFormLayout, QScrollArea,
    QSizePolicy, QAbstractItemView
)

from PIL import Image, ImageOps

try:
    import rawpy
except ImportError:
    rawpy = None

try:
    import pillow_heif
    pillow_heif.register_heif_opener()
except Exception:
    pass

try:
    from send2trash import send2trash
except ImportError:
    send2trash = None


APP_VERSION = "1.2.0"
APP_ID = "ua.photosort.app"
LOCAL_CERT_SUBJECT = "PhotoSort Local Code Signing"


def get_arch_label() -> str:
    machine = platform.machine().lower()
    if "arm64" in machine or "aarch64" in machine:
        return "ARM64"
    if "amd64" in machine or "x86_64" in machine:
        return "x64 (Intel/AMD)"
    return platform.machine() or "unknown"


def resource_path(rel_path: str) -> Path:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    return base / rel_path


def find_local_cert_path() -> Optional[Path]:
    candidates = [
        resource_path("certs/PhotoSort-LocalCert.cer"),
        Path(__file__).resolve().parent / "certs" / "PhotoSort-LocalCert.cer",
    ]
    if getattr(sys, "frozen", False):
        exe_dir = Path(sys.executable).resolve().parent
        candidates.extend([
            exe_dir / "certs" / "PhotoSort-LocalCert.cer",
            exe_dir / "_internal" / "certs" / "PhotoSort-LocalCert.cer",
            exe_dir / "PhotoSort-LocalCert.cer",
        ])
    for cand in candidates:
        if cand.exists():
            return cand
    return None


def is_local_cert_trusted_windows() -> Optional[bool]:
    if os.name != "nt":
        return None
    try:
        cmd = (
            "if (Get-ChildItem Cert:\\LocalMachine\\Root, Cert:\\CurrentUser\\Root "
            "-ErrorAction SilentlyContinue | Where-Object { $_.Subject -like "
            f"'*{LOCAL_CERT_SUBJECT}*' "
            "}) { 'YES' } else { 'NO' }"
        )
        res = subprocess.run(
            ["powershell", "-NoProfile", "-Command", cmd],
            capture_output=True,
            text=True,
            timeout=6,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        out = (res.stdout or "").strip().upper()
        if out == "YES":
            return True
        if out == "NO":
            return False
    except Exception:
        pass
    return None


RAW_EXTS = {
    ".cr3", ".cr2", ".crw", ".nef", ".nrw", ".arw", ".srf", ".sr2",
    ".dng", ".raf", ".orf", ".rw2", ".pef", ".srw", ".3fr", ".iiq", ".erf"
}
IMAGE_EXTS = {
    ".jpg", ".jpeg", ".png", ".heic", ".heif", ".webp", ".tif", ".tiff", ".bmp", ".gif"
}
VIDEO_EXTS = {
    ".mp4", ".mov", ".m4v", ".avi", ".mkv", ".mts", ".m2ts", ".webm", ".wmv", ".3gp"
}
ALL_MEDIA_EXTS = RAW_EXTS | IMAGE_EXTS | VIDEO_EXTS

COLOR_LABELS = [
    ("none", "Без мітки", None),
    ("red", "Червона", "#ef4444"),
    ("yellow", "Жовта", "#eab308"),
    ("green", "Зелена", "#22c55e"),
    ("blue", "Синя", "#3b82f6"),
    ("purple", "Фіолетова", "#a855f7"),
]
LABEL_COLOR_MAP = {k: c for k, _, c in COLOR_LABELS}

THEMES = {
    "graphite": ("Графіт", "#1e1f22", "#26282c", "#18191c", "#f3f4f6", "#9ca3af", "#3b82f6"),
    "midnight": ("Опівнічна", "#111622", "#182032", "#0d111a", "#f1f5f9", "#94a3b8", "#60a5fa"),
    "warm": ("Тепла темна", "#201d1a", "#2a2622", "#191614", "#f5f5f4", "#a8a29e", "#f59e0b"),
    "light": ("Світла", "#f3f4f6", "#ffffff", "#e5e7eb", "#111827", "#4b5563", "#2563eb"),
}


@dataclass
class PhotoAnnotations:
    rating: int = 0
    label: str = "none"
    tagged: bool = False
    rotation: int = 0
    caption: str = ""
    keywords: List[str] = field(default_factory=list)


@dataclass
class MediaItem:
    path: Path
    size: int
    mtime: float
    is_video: bool
    is_raw: bool
    ann: PhotoAnnotations = field(default_factory=PhotoAnnotations)

    @property
    def name(self) -> str:
        return self.path.name

    @property
    def ext(self) -> str:
        return self.path.suffix.lstrip(".").upper()


# ---------------------------------------------------------------------------
# XMP Sidecar (сумісний з macOS PhotoSort та Photo Mechanic)
# ---------------------------------------------------------------------------

def xmp_sidecar_path(media_path: Path) -> Path:
    return media_path.with_suffix(".xmp")


def read_xmp(media_path: Path) -> PhotoAnnotations:
    ann = PhotoAnnotations()
    xp = xmp_sidecar_path(media_path)
    if not xp.exists():
        return ann
    try:
        text = xp.read_text(encoding="utf-8", errors="ignore")
        m = re.search(r'xmp:Rating="(\d+)"', text)
        if m:
            ann.rating = max(0, min(5, int(m.group(1))))
        m = re.search(r'xmp:Label="([^"]*)"', text)
        if m:
            val = m.group(1).strip().lower()
            label_map = {"red": "red", "yellow": "yellow", "green": "green", "blue": "blue", "purple": "purple"}
            ann.label = label_map.get(val, "none")
        m = re.search(r'photomechanic:Tagged="(True|true|1)"', text)
        if m:
            ann.tagged = True
        m = re.search(r'photomechanic:Rotation="(-?\d+)"', text)
        if m:
            ann.rotation = int(m.group(1)) % 360
    except Exception:
        pass
    return ann


def write_xmp(media_path: Path, ann: PhotoAnnotations) -> None:
    xp = xmp_sidecar_path(media_path)
    label_str = ann.label.capitalize() if ann.label != "none" else ""
    tagged_str = "True" if ann.tagged else "False"
    xml = f"""<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:xmp="http://ns.adobe.com/xap/1.0/"
    xmlns:photomechanic="http://ns.camerabits.com/photomechanic/1.0/"
    xmp:Rating="{ann.rating}"
    xmp:Label="{label_str}"
    photomechanic:Tagged="{tagged_str}"
    photomechanic:Rotation="{ann.rotation % 360}"/>
 </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>"""
    try:
        xp.write_text(xml, encoding="utf-8")
    except Exception:
        pass


# ---------------------------------------------------------------------------
# Швидке завантаження зображень (RAW embedded thumb + Pillow)
# ---------------------------------------------------------------------------

def extract_embedded_jpeg(path: Path, max_read_bytes: int = 32 * 1024 * 1024) -> Optional[Image.Image]:
    """Pure-Python витяг найбільшого вбудованого JPEG-прев'ю з RAW (fallback для ARM64 без rawpy)."""
    try:
        with open(path, "rb") as f:
            data = f.read(max_read_bytes)
    except Exception:
        return None

    valid_markers = {0xE0, 0xE1, 0xE2, 0xE3, 0xDB, 0xC0, 0xC1, 0xC2, 0xC4, 0xDD, 0xED, 0xEE}
    best_pref: Optional[Tuple[int, Image.Image]] = None
    best_any: Optional[Tuple[int, Image.Image]] = None
    pos = 0
    n = len(data)
    while pos < n - 4:
        start = data.find(b"\xff\xd8\xff", pos)
        if start == -1 or start + 3 >= n:
            break
        if data[start + 3] not in valid_markers:
            pos = start + 3
            continue

        end_search = start + 2
        found_valid = False
        attempts = 0
        while end_search < n and attempts < 8:
            end = data.find(b"\xff\xd9", end_search)
            if end == -1:
                break
            end_pos = end + 2
            size = end_pos - start
            if size >= 256:
                attempts += 1
                try:
                    img = Image.open(BytesIO(data[start:end_pos]))
                    img.load()
                    if img.format == "JPEG":
                        area = img.width * img.height
                        if area >= 400 * 300:
                            if best_pref is None or area > best_pref[0]:
                                best_pref = (area, img.copy())
                        if best_any is None or area > best_any[0]:
                            best_any = (area, img.copy())
                        found_valid = True
                        pos = end_pos
                        break
                except Exception:
                    pass
            end_search = end + 2
        if not found_valid:
            pos = start + 3

    chosen = best_pref[1] if best_pref is not None else (best_any[1] if best_any is not None else None)
    if chosen is None:
        return None
    try:
        chosen = ImageOps.exif_transpose(chosen)
        return chosen.convert("RGB")
    except Exception:
        return chosen.convert("RGB") if chosen.mode != "RGB" else chosen


def load_pil_image(path: Path, max_side: Optional[int] = None, fast_raw: bool = True) -> Optional[Image.Image]:
    ext = path.suffix.lower()
    if ext in VIDEO_EXTS:
        return None
    try:
        if ext in RAW_EXTS:
            if rawpy is not None:
                try:
                    with rawpy.imread(str(path)) as raw:
                        if fast_raw:
                            try:
                                thumb = raw.extract_thumb()
                                if thumb.format == rawpy.ThumbFormat.JPEG:
                                    img = Image.open(BytesIO(thumb.data))
                                    img = ImageOps.exif_transpose(img)
                                    img.load()
                                    if max_side:
                                        img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
                                    return img
                                elif thumb.format == rawpy.ThumbFormat.BITMAP:
                                    img = Image.fromarray(thumb.data)
                                    if max_side:
                                        img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
                                    return img
                            except Exception:
                                pass
                        rgb = raw.postprocess(use_camera_wb=True, half_size=bool(max_side and max_side <= 1600))
                        img = Image.fromarray(rgb)
                        if max_side:
                            img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
                        return img
                except Exception:
                    pass
            # Fallback без rawpy (особливо актуально на Windows ARM64)
            img = extract_embedded_jpeg(path)
            if img is not None:
                if max_side:
                    img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
                return img
        img = Image.open(path)
        img = ImageOps.exif_transpose(img)
        if max_side:
            img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
        return img.convert("RGB")
    except Exception:
        return None


def pil_to_qimage(img: Image.Image, rotation: int = 0) -> QImage:
    if rotation % 360 != 0:
        img = img.rotate(-(rotation % 360), expand=True)
    if img.mode != "RGBA":
        img = img.convert("RGBA")
    data = img.tobytes("raw", "RGBA")
    qimg = QImage(data, img.width, img.height, img.width * 4, QImage.Format.Format_RGBA8888)
    return qimg.copy()


def pil_to_qpixmap(img: Image.Image, rotation: int = 0) -> QPixmap:
    return QPixmap.fromImage(pil_to_qimage(img, rotation=rotation))


class ThumbSignals(QObject):
    loaded = Signal(str, QImage)


class ThumbWorker(QRunnable):
    def __init__(self, path: Path, size: int, rotation: int, signals: ThumbSignals):
        super().__init__()
        self.path = path
        self.size = size
        self.rotation = rotation
        self.signals = signals

    def run(self) -> None:
        img = load_pil_image(self.path, max_side=self.size, fast_raw=True)
        if img is not None:
            qimg = pil_to_qimage(img, rotation=self.rotation)
            self.signals.loaded.emit(str(self.path), qimg)


class TransferSignals(QObject):
    progress = Signal(int, int, str)
    finished = Signal(int, int, int, str)


class TransferWorker(QRunnable):
    def __init__(self, plan: List[Tuple[Path, Path, bool]], move: bool, verb: str, dest_name: str, signals: TransferSignals):
        super().__init__()
        self.plan = plan
        self.move = move
        self.verb = verb
        self.dest_name = dest_name
        self.signals = signals

    def run(self) -> None:
        ok = 0
        failed = 0
        total = len(self.plan)
        for i, (src, dst, replace_existing) in enumerate(self.plan, start=1):
            try:
                if replace_existing and dst.exists():
                    dst.unlink()
                if self.move:
                    try:
                        os.replace(src, dst)
                    except OSError:
                        shutil.copy2(src, dst)
                        src.unlink()
                else:
                    shutil.copy2(src, dst)
                # Переносимо або копіюємо XMP sidecar разом із файлом
                src_xmp = xmp_sidecar_path(src)
                if src_xmp.exists():
                    dst_xmp = xmp_sidecar_path(dst)
                    if self.move:
                        try:
                            os.replace(src_xmp, dst_xmp)
                        except OSError:
                            shutil.copy2(src_xmp, dst_xmp)
                            src_xmp.unlink()
                    else:
                        shutil.copy2(src_xmp, dst_xmp)
                ok += 1
            except Exception:
                failed += 1
            self.signals.progress.emit(i, total, self.verb)
        self.signals.finished.emit(ok, failed, total, self.dest_name)


class ExportWorker(QRunnable):
    def __init__(self, items: List[MediaItem], dest: Path, fmt: str, max_px: Optional[int], quality: int, signals: TransferSignals):
        super().__init__()
        self.items = items
        self.dest = dest
        self.fmt = fmt
        self.max_px = max_px
        self.quality = quality
        self.signals = signals

    def run(self) -> None:
        ok = 0
        failed = 0
        total = len(self.items)
        ext_map = {"JPEG": ".jpg", "PNG": ".png", "TIFF": ".tif", "WEBP": ".webp"}
        out_ext = ext_map.get(self.fmt, ".jpg")
        for i, item in enumerate(self.items, start=1):
            try:
                img = load_pil_image(item.path, max_side=self.max_px, fast_raw=False)
                if img is None:
                    failed += 1
                else:
                    if item.ann.rotation % 360 != 0:
                        img = img.rotate(-(item.ann.rotation % 360), expand=True)
                    out_path = self.dest / (item.path.stem + out_ext)
                    n = 1
                    while out_path.exists():
                        out_path = self.dest / f"{item.path.stem}-{n}{out_ext}"
                        n += 1
                    save_kwargs = {}
                    if self.fmt in ("JPEG", "WEBP"):
                        save_kwargs["quality"] = self.quality
                    if self.fmt == "JPEG":
                        img = img.convert("RGB")
                    img.save(out_path, format=self.fmt, **save_kwargs)
                    ok += 1
            except Exception:
                failed += 1
            self.signals.progress.emit(i, total, "Експорт")
        self.signals.finished.emit(ok, failed, total, self.dest.name)


# ---------------------------------------------------------------------------
# Плавний зум у точку курсора + перегортання (QGraphicsView)
# ---------------------------------------------------------------------------

class SmoothZoomView(QGraphicsView):
    zoomChanged = Signal(float)
    swipeRequested = Signal(int)

    def __init__(self, parent=None):
        super().__init__(parent)
        self._scene = QGraphicsScene(self)
        self.setScene(self._scene)
        self._pix_item = QGraphicsPixmapItem()
        self._pix_item.setTransformationMode(Qt.TransformationMode.SmoothTransformation)
        self._scene.addItem(self._pix_item)

        self.setBackgroundBrush(QColor("#141416"))
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        self.setTransformationAnchor(QGraphicsView.ViewportAnchor.AnchorUnderMouse)
        self.setResizeAnchor(QGraphicsView.ViewportAnchor.AnchorViewCenter)
        self.setDragMode(QGraphicsView.DragMode.NoDrag)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)

        self._base_scale = 1.0
        self._zoom = 1.0
        self._last_swipe_ts = 0.0

    def set_pixmap(self, pm: QPixmap, reset: bool = True) -> None:
        self._pix_item.setPixmap(pm)
        self._scene.setSceneRect(QRectF(pm.rect()))
        if reset:
            self.fit_to_view()

    def fit_to_view(self) -> None:
        if self._pix_item.pixmap().isNull():
            return
        self.resetTransform()
        self.fitInView(self._pix_item, Qt.AspectRatioMode.KeepAspectRatio)
        self._base_scale = max(0.001, self.transform().m11())
        self._zoom = 1.0
        self.setDragMode(QGraphicsView.DragMode.NoDrag)
        self.zoomChanged.emit(self._zoom)

    def set_zoom(self, target: float) -> None:
        if self._pix_item.pixmap().isNull():
            return
        target = max(1.0, min(8.0, target))
        if target <= 1.02:
            self.fit_to_view()
            return
        factor = target / self._zoom
        self.scale(factor, factor)
        self._zoom = target
        self.setDragMode(QGraphicsView.DragMode.ScrollHandDrag)
        self.zoomChanged.emit(self._zoom)

    def resizeEvent(self, event) -> None:
        super().resizeEvent(event)
        if self._zoom <= 1.02:
            self.fit_to_view()

    def wheelEvent(self, event: QWheelEvent) -> None:
        if self._pix_item.pixmap().isNull():
            return
        pd = event.pixelDelta()
        ad = event.angleDelta()
        dx = pd.x() if not pd.isNull() else ad.x()
        dy = pd.y() if not pd.isNull() else ad.y()

        # Горизонтальний свайп тачпадом при 100% вміщенні -> наступне / попереднє фото
        if self._zoom <= 1.02 and abs(dx) > abs(dy) and abs(dx) > 15:
            now = time.monotonic()
            if now - self._last_swipe_ts > 0.28:
                self._last_swipe_ts = now
                self.swipeRequested.emit(1 if dx < 0 else -1)
            event.accept()
            return

        if dy == 0:
            return
        step = 1.15 if dy > 0 else (1.0 / 1.15)
        new_zoom = self._zoom * step
        if new_zoom <= 1.03:
            self.fit_to_view()
        elif new_zoom <= 8.0:
            self.scale(step, step)
            self._zoom = new_zoom
            self.setDragMode(QGraphicsView.DragMode.ScrollHandDrag)
            self.zoomChanged.emit(self._zoom)
        event.accept()

    def mouseDoubleClickEvent(self, event) -> None:
        if self._pix_item.pixmap().isNull():
            return
        if self._zoom > 1.05:
            self.fit_to_view()
        else:
            scene_pos = self.mapToScene(event.position().toPoint())
            self.set_zoom(2.5)
            self.centerOn(scene_pos)
        event.accept()


# ---------------------------------------------------------------------------
# Сітка фото (клік по сірому фону знімає виділення і синю рамку)
# ---------------------------------------------------------------------------

class PhotoGridWidget(QListWidget):
    emptySpaceClicked = Signal()
    contextMenuRequested = Signal(object, object)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setViewMode(QListWidget.ViewMode.IconMode)
        self.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.setMovement(QListWidget.Movement.Static)
        self.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        self.setSpacing(10)
        self.setDragEnabled(True)
        self.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.setUniformItemSizes(True)

    def mousePressEvent(self, event) -> None:
        item = self.itemAt(event.position().toPoint())
        if item is None and event.button() == Qt.MouseButton.LeftButton:
            self.clearSelection()
            self.setCurrentItem(None)
            self.emptySpaceClicked.emit()
            event.accept()
            return
        super().mousePressEvent(event)

    def startDrag(self, supportedActions) -> None:
        items = self.selectedItems()
        if not items:
            return
        urls = [QUrl.fromLocalFile(it.data(Qt.ItemDataRole.UserRole)) for it in items]
        mime = QMimeData()
        mime.setUrls(urls)
        drag = QDrag(self)
        drag.setMimeData(mime)
        drag.exec(Qt.DropAction.MoveAction | Qt.DropAction.CopyAction, Qt.DropAction.MoveAction)


# ---------------------------------------------------------------------------
# Дерево папок із підтримкою Drag & Drop (переміщення за замовчуванням, Alt = копія)
# ---------------------------------------------------------------------------

class FolderTreeWidget(QTreeWidget):
    filesDroppedOnFolder = Signal(list, str, bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setHeaderHidden(True)
        self.setAcceptDrops(True)
        self.setDropIndicatorShown(True)

    def dragEnterEvent(self, event) -> None:
        if event.mimeData().hasUrls():
            event.acceptProposedAction()
        else:
            super().dragEnterEvent(event)

    def dragMoveEvent(self, event) -> None:
        if event.mimeData().hasUrls():
            event.acceptProposedAction()
        else:
            super().dragMoveEvent(event)

    def dropEvent(self, event) -> None:
        if not event.mimeData().hasUrls():
            return
        target_item = self.itemAt(event.position().toPoint())
        if target_item is None:
            return
        dest_path = target_item.data(0, Qt.ItemDataRole.UserRole)
        if not dest_path or not os.path.isdir(dest_path):
            return
        paths = [u.toLocalFile() for u in event.mimeData().urls() if u.isLocalFile()]
        copy_mode = bool(event.modifiers() & Qt.KeyboardModifier.AltModifier)
        self.filesDroppedOnFolder.emit(paths, dest_path, not copy_mode)
        event.acceptProposedAction()


# ---------------------------------------------------------------------------
# Діалог конфлікту файлів (Замінити / Дубль / Перейменувати / Пропустити)
# ---------------------------------------------------------------------------

class ConflictDialog(QDialog):
    def __init__(self, filename: str, dest_name: str, suggested: str, remaining: int, parent=None):
        super().__init__(parent)
        self.setWindowTitle("Файл уже існує")
        self.choice = "cancel"
        self.new_name = suggested
        self.apply_all = False

        layout = QVBoxLayout(self)
        msg = f"У папці «{dest_name}» вже є файл «{filename}»."
        if remaining > 0:
            msg += f" (ще конфліктів: {remaining})"
        layout.addWidget(QLabel(msg))

        self.name_edit = QLineEdit(suggested)
        layout.addWidget(QLabel("Нове ім'я (для «Перейменувати»):"))
        layout.addWidget(self.name_edit)

        self.all_cb = QCheckBox(f"Застосувати до всіх конфліктів ({remaining + 1})")
        if remaining == 0:
            self.all_cb.setVisible(False)
        layout.addWidget(self.all_cb)

        btns = QHBoxLayout()
        for label, key in [
            ("Замінити", "replace"),
            ("Копіювати дубль", "duplicate"),
            ("Перейменувати", "rename"),
            ("Пропустити", "skip"),
            ("Скасувати", "cancel"),
        ]:
            b = QPushButton(label)
            b.clicked.connect(lambda checked=False, k=key: self._pick(k))
            btns.addWidget(b)
        layout.addLayout(btns)

    def _pick(self, key: str) -> None:
        self.choice = key
        self.new_name = self.name_edit.text().strip()
        self.apply_all = self.all_cb.isChecked()
        self.accept()


# ---------------------------------------------------------------------------
# Діалог експорту / конвертації
# ---------------------------------------------------------------------------

class ExportDialog(QDialog):
    def __init__(self, count: int, parent=None):
        super().__init__(parent)
        self.setWindowTitle(f"Експорт фото ({count})")
        self.resize(400, 220)
        layout = QFormLayout(self)

        self.fmt_combo = QComboBox()
        self.fmt_combo.addItems(["JPEG", "PNG", "TIFF", "WEBP"])
        layout.addRow("Формат:", self.fmt_combo)

        self.size_combo = QComboBox()
        self.size_combo.addItems(["Оригінал", "4000 px", "2560 px", "1920 px", "1280 px"])
        layout.addRow("Розмір (довга сторона):", self.size_combo)

        self.quality_spin = QSpinBox()
        self.quality_spin.setRange(50, 100)
        self.quality_spin.setValue(90)
        self.quality_spin.setSuffix("%")
        layout.addRow("Якість:", self.quality_spin)

        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setText("Обрати папку й експортувати…")
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText("Скасувати")
        buttons.accepted.connect(self.accept)
        buttons.rejected.connect(self.reject)
        layout.addRow(buttons)

    def selected_max_px(self) -> Optional[int]:
        txt = self.size_combo.currentText()
        if txt == "Оригінал":
            return None
        return int(txt.split()[0])


class CertificateDialog(QDialog):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle("Сертифікат і про програму — PhotoSort")
        self.resize(480, 300)
        self.cer_path = find_local_cert_path()

        layout = QVBoxLayout(self)
        header = QLabel(f"PhotoSort v{APP_VERSION} • Windows {get_arch_label()}")
        font = header.font()
        font.setBold(True)
        font.setPointSize(12)
        header.setFont(font)
        layout.addWidget(header)

        raw_status = "rawpy (LibRaw)" if rawpy is not None else "вбудований pure-Python екстрактор JPEG-прев'ю"
        heif_status = "увімкнено" if "pillow_heif" in sys.modules else "недоступно"
        layout.addWidget(QLabel(f"RAW-рушій: {raw_status}\nHEIC/HEIF: {heif_status}"))

        self.status_lbl = QLabel("")
        self.status_lbl.setWordWrap(True)
        layout.addWidget(self.status_lbl)

        note = QLabel(
            "Локальний сертифікат Authenticode додає довіру до PhotoSort.exe "
            "та майбутніх оновлень на цьому ПК після додавання до сховищ "
            "Root і TrustedPublisher."
        )
        note.setWordWrap(True)
        layout.addWidget(note)

        btns = QHBoxLayout()
        self.btn_install = QPushButton("Встановити локальний сертифікат у Windows (UAC)")
        self.btn_install.clicked.connect(self._install_cert)
        btns.addWidget(self.btn_install)

        btn_folder = QPushButton("Папка сертифіката")
        btn_folder.setEnabled(self.cer_path is not None)
        btn_folder.clicked.connect(self._open_cert_folder)
        btns.addWidget(btn_folder)
        layout.addLayout(btns)

        close_box = QDialogButtonBox(QDialogButtonBox.StandardButton.Close)
        close_box.button(QDialogButtonBox.StandardButton.Close).setText("Закрити")
        close_box.rejected.connect(self.reject)
        layout.addWidget(close_box)

        self._refresh_status()

    def _refresh_status(self) -> None:
        if self.cer_path is None:
            self.status_lbl.setText("Локальний сертифікат: файл PhotoSort-LocalCert.cer не знайдено.")
            self.btn_install.setEnabled(False)
            return
        trusted = is_local_cert_trusted_windows()
        if trusted is True:
            state_txt = "Довірений у Windows (Root)"
        elif trusted is False:
            state_txt = "Ще не встановлено у довірені сховища Windows"
        else:
            state_txt = "Доступний (перевірка довіри працює лише у Windows)"
        self.status_lbl.setText(f"Сертифікат: {self.cer_path.name}\nСтатус: {state_txt}\nШлях: {self.cer_path}")
        self.btn_install.setEnabled(os.name == "nt")

    def _install_cert(self) -> None:
        if os.name != "nt" or self.cer_path is None:
            return
        cer_str = str(self.cer_path)
        params = f'/c certutil -addstore -f Root "{cer_str}" && certutil -addstore -f TrustedPublisher "{cer_str}" && pause'
        try:
            rc = ctypes.windll.shell32.ShellExecuteW(None, "runas", "cmd.exe", params, None, 1)
            if rc <= 32:
                QMessageBox.warning(self, "Сертифікат", f"Не вдалося запустити встановлення (код {rc}).")
        except Exception as e:
            QMessageBox.warning(self, "Сертифікат", f"Помилка запуску UAC:\n{e}")
        self._refresh_status()

    def _open_cert_folder(self) -> None:
        if self.cer_path is None:
            return
        p = str(self.cer_path)
        if os.name == "nt":
            subprocess.Popen(["explorer", f"/select,{p}"])
        elif sys.platform == "darwin":
            subprocess.Popen(["open", "-R", p])


# ---------------------------------------------------------------------------
# Головне вікно PhotoSort
# ---------------------------------------------------------------------------

class PhotoSortWindow(QMainWindow):
    def __init__(self, initial_folder: Optional[Path] = None):
        super().__init__()
        self.setWindowTitle(f"PhotoSort {APP_VERSION} — Windows {get_arch_label()}")
        self.resize(1380, 860)

        self.settings = QSettings("PhotoSort", "PhotoSortWindows")
        self.theme_key = self.settings.value("theme", "graphite")
        self.current_folder: Optional[Path] = None
        self.items: List[MediaItem] = []
        self.visible: List[MediaItem] = []
        self.item_by_path: Dict[str, MediaItem] = {}
        self.thumb_cache: Dict[str, QPixmap] = {}

        self.min_rating = 0
        self.exact_rating: Optional[int] = None
        self.rating_only = False
        self.search_text = ""
        self.thumb_size = int(self.settings.value("thumbSize", 170))
        self.busy = False

        self.pool = QThreadPool.globalInstance()
        self.thumb_signals = ThumbSignals()
        self.thumb_signals.loaded.connect(self._on_thumb_loaded)
        self.transfer_signals = TransferSignals()
        self.transfer_signals.progress.connect(self._on_op_progress)
        self.transfer_signals.finished.connect(self._on_op_finished)

        self._build_ui()
        self._apply_theme(self.theme_key)
        self._populate_sidebar()

        if initial_folder and initial_folder.is_dir():
            self.open_folder(initial_folder)
        else:
            last = self.settings.value("lastFolder", "")
            if last and os.path.isdir(last):
                self.open_folder(Path(last))

    def _build_ui(self) -> None:
        # Верхня панель інструментів
        tb = QToolBar("Головна")
        tb.setMovable(False)
        self.addToolBar(tb)

        act_open = QAction("Відкрити папку", self)
        act_open.setShortcut("Ctrl+O")
        act_open.triggered.connect(self.choose_folder)
        tb.addAction(act_open)

        act_reload = QAction("Оновити", self)
        act_reload.setShortcut("F5")
        act_reload.triggered.connect(lambda: self.current_folder and self.open_folder(self.current_folder))
        tb.addAction(act_reload)

        tb.addSeparator()

        self.btn_star_filter = QPushButton("★ Тільки з рейтингом")
        self.btn_star_filter.setCheckable(True)
        self.btn_star_filter.clicked.connect(self.toggle_star_filter)
        tb.addWidget(self.btn_star_filter)

        self.btn_export = QPushButton("Експорт фото…")
        self.btn_export.clicked.connect(self.open_export_dialog)
        tb.addWidget(self.btn_export)

        self.btn_cert = QPushButton("Сертифікат")
        self.btn_cert.setToolTip("Інформація про версію, архітектуру та локальний сертифікат")
        self.btn_cert.clicked.connect(self.open_certificate_dialog)
        tb.addWidget(self.btn_cert)

        tb.addSeparator()

        tb.addWidget(QLabel(" Розмір: "))
        self.size_slider = QSlider(Qt.Orientation.Horizontal)
        self.size_slider.setRange(100, 340)
        self.size_slider.setValue(self.thumb_size)
        self.size_slider.setFixedWidth(110)
        self.size_slider.valueChanged.connect(self._on_thumb_size_changed)
        tb.addWidget(self.size_slider)

        tb.addSeparator()

        self.theme_combo = QComboBox()
        for k, v in THEMES.items():
            self.theme_combo.addItem(v[0], k)
        idx = self.theme_combo.findData(self.theme_key)
        if idx >= 0:
            self.theme_combo.setCurrentIndex(idx)
        self.theme_combo.currentIndexChanged.connect(lambda _: self._apply_theme(self.theme_combo.currentData()))
        tb.addWidget(self.theme_combo)

        spacer = QWidget()
        spacer.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Preferred)
        tb.addWidget(spacer)

        self.search_edit = QLineEdit()
        self.search_edit.setPlaceholderText("Пошук за ім'ям…")
        self.search_edit.setFixedWidth(220)
        self.search_edit.textChanged.connect(self._on_search)
        tb.addWidget(self.search_edit)

        # Основний спліттер
        splitter = QSplitter(Qt.Orientation.Horizontal)
        self.setCentralWidget(splitter)

        # 1. Ліва панель: диски та папки
        self.tree = FolderTreeWidget()
        self.tree.setMinimumWidth(220)
        self.tree.itemClicked.connect(self._on_tree_clicked)
        self.tree.itemExpanded.connect(self._on_tree_expanded)
        self.tree.filesDroppedOnFolder.connect(self._on_files_dropped)
        splitter.addWidget(self.tree)

        # 2. Центр: стек Сітка / Перегляд
        self.stack = QStackedWidget()
        splitter.addWidget(self.stack)

        self.grid = PhotoGridWidget()
        self.grid.setIconSize(QSize(self.thumb_size, self.thumb_size))
        self.grid.setGridSize(QSize(self.thumb_size + 26, self.thumb_size + 52))
        self.grid.itemSelectionChanged.connect(self._on_selection_changed)
        self.grid.itemDoubleClicked.connect(lambda _: self.open_preview())
        self.grid.emptySpaceClicked.connect(self._on_selection_changed)
        self.grid.customContextMenuRequested.connect(self._show_grid_context_menu)
        self.stack.addWidget(self.grid)

        # Сторінка повноекранного перегляду
        preview_page = QWidget()
        pv_layout = QVBoxLayout(preview_page)
        pv_layout.setContentsMargins(0, 0, 0, 0)
        pv_layout.setSpacing(0)

        self.zoom_view = SmoothZoomView()
        self.zoom_view.zoomChanged.connect(self._on_zoom_changed)
        self.zoom_view.swipeRequested.connect(self._step_preview)
        self.zoom_view.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.zoom_view.customContextMenuRequested.connect(self._show_preview_context_menu)
        pv_layout.addWidget(self.zoom_view, 1)

        hud = QFrame()
        hud.setObjectName("PreviewHUD")
        hud_l = QHBoxLayout(hud)
        hud_l.setContentsMargins(12, 8, 12, 8)
        self.hud_name = QLabel("")
        self.hud_zoom = QPushButton("Вмістити")
        self.hud_zoom.clicked.connect(lambda: self.zoom_view.fit_to_view() if self.zoom_view._zoom > 1.05 else self.zoom_view.set_zoom(2.5))

        btn_back = QPushButton("← Сітка (Esc)")
        btn_back.clicked.connect(self.close_preview)
        btn_prev = QPushButton("◀")
        btn_prev.clicked.connect(lambda: self._step_preview(-1))
        btn_next = QPushButton("▶")
        btn_next.clicked.connect(lambda: self._step_preview(1))
        btn_rot_l = QPushButton("↺ -90°")
        btn_rot_l.clicked.connect(lambda: self.rotate_selected(-90))
        btn_rot_r = QPushButton("↻ +90°")
        btn_rot_r.clicked.connect(lambda: self.rotate_selected(90))
        btn_exp = QPushButton("Експорт…")
        btn_exp.clicked.connect(self.open_export_dialog)
        btn_copy_f = QPushButton("Копіювати в…")
        btn_copy_f.clicked.connect(lambda: self.transfer_dialog(move=False))
        btn_move_f = QPushButton("Перемістити в…")
        btn_move_f.clicked.connect(lambda: self.transfer_dialog(move=True))

        for w in [btn_back, btn_prev, btn_next, self.hud_name, self.hud_zoom, btn_rot_l, btn_rot_r, btn_copy_f, btn_move_f, btn_exp]:
            hud_l.addWidget(w)
        pv_layout.addWidget(hud)
        self.stack.addWidget(preview_page)

        # 3. Права панель інформації
        info_scroll = QScrollArea()
        info_scroll.setWidgetResizable(True)
        info_scroll.setMinimumWidth(260)
        info_box = QWidget()
        self.info_layout = QVBoxLayout(info_box)
        self.info_layout.setAlignment(Qt.AlignmentFlag.AlignTop)

        self.info_title = QLabel("Немає вибраного файлу")
        self.info_title.setWordWrap(True)
        font = self.info_title.font()
        font.setBold(True)
        font.setPointSize(11)
        self.info_title.setFont(font)
        self.info_layout.addWidget(self.info_title)

        self.chk_tag = QCheckBox("Позначено (T)")
        self.chk_tag.clicked.connect(self.toggle_tag_selected)
        self.info_layout.addWidget(self.chk_tag)

        self.info_layout.addWidget(QLabel("Оцінити фото:"))
        stars_row = QHBoxLayout()
        self.star_btns: List[QPushButton] = []
        for r in range(1, 6):
            b = QPushButton("☆")
            b.setFixedWidth(34)
            b.clicked.connect(lambda checked=False, rating=r: self.set_rating_selected(rating))
            self.star_btns.append(b)
            stars_row.addWidget(b)
        self.info_layout.addLayout(stars_row)

        self.info_layout.addWidget(QLabel("Кольорова мітка (6–9):"))
        lbl_row = QHBoxLayout()
        self.label_btns: Dict[str, QPushButton] = {}
        for key, title, hex_color in COLOR_LABELS:
            if key == "purple":
                continue
            b = QPushButton("✕" if key == "none" else "●")
            b.setFixedWidth(30)
            b.setToolTip(title)
            if hex_color:
                b.setStyleSheet(f"color: {hex_color}; font-size: 16px;")
            b.clicked.connect(lambda checked=False, k=key: self.set_label_selected(k))
            self.label_btns[key] = b
            lbl_row.addWidget(b)
        self.info_layout.addLayout(lbl_row)

        self.info_layout.addWidget(QLabel("ПОКАЗАТИ ЗА РЕЙТИНГОМ:"))
        rf_row = QHBoxLayout()
        btn_r_any = QPushButton("★+")
        btn_r_any.clicked.connect(lambda: self.show_only_rating(None))
        rf_row.addWidget(btn_r_any)
        for r in range(1, 6):
            b = QPushButton(f"{r}★")
            b.setFixedWidth(36)
            b.clicked.connect(lambda checked=False, rating=r: self.show_only_rating(rating))
            rf_row.addWidget(b)
        btn_r_all = QPushButton("Усі")
        btn_r_all.clicked.connect(self.reset_filters)
        rf_row.addWidget(btn_r_all)
        self.info_layout.addLayout(rf_row)

        self.info_layout.addWidget(QLabel("Поворот:"))
        rot_row = QHBoxLayout()
        b_rl = QPushButton("↺ -90°")
        b_rl.clicked.connect(lambda: self.rotate_selected(-90))
        b_rr = QPushButton("↻ +90°")
        b_rr.clicked.connect(lambda: self.rotate_selected(90))
        b_r0 = QPushButton("0°")
        b_r0.clicked.connect(self.reset_rotation_selected)
        rot_row.addWidget(b_rl)
        rot_row.addWidget(b_rr)
        rot_row.addWidget(b_r0)
        self.info_layout.addLayout(rot_row)

        self.info_meta = QLabel("")
        self.info_meta.setWordWrap(True)
        self.info_layout.addWidget(self.info_meta)

        for label, cb in [
            ("Копіювати в папку…", lambda: self.transfer_dialog(move=False)),
            ("Перемістити в папку…", lambda: self.transfer_dialog(move=True)),
            ("Експортувати фото…", self.open_export_dialog),
            ("Показати у Провіднику", self.reveal_in_explorer),
            ("Перемістити у Кошик", self.trash_selected),
        ]:
            b = QPushButton(label)
            b.clicked.connect(cb)
            self.info_layout.addWidget(b)

        info_scroll.setWidget(info_box)
        splitter.addWidget(info_scroll)
        splitter.setSizes([240, 860, 280])

        # Нижня панель статусу з прогрес-баром %
        sb = self.statusBar()
        self.status_label = QLabel("Готово")
        self.progress_bar = QProgressBar()
        self.progress_bar.setFixedWidth(180)
        self.progress_bar.setVisible(False)
        self.progress_pct = QLabel("")
        self.progress_pct.setVisible(False)
        sb.addWidget(self.status_label, 1)
        sb.addPermanentWidget(self.progress_bar)
        sb.addPermanentWidget(self.progress_pct)

        # Гарячі клавіші (підтримка англійської та української розкладок)
        QShortcut(QKeySequence("T"), self, self.toggle_tag_selected)
        QShortcut(QKeySequence("Е"), self, self.toggle_tag_selected)
        QShortcut(QKeySequence("Z"), self, self.toggle_zoom_preview)
        QShortcut(QKeySequence("Я"), self, self.toggle_zoom_preview)
        QShortcut(QKeySequence("Escape"), self, self._on_escape)
        QShortcut(QKeySequence("Return"), self, self.toggle_preview)
        QShortcut(QKeySequence("Space"), self, self.toggle_preview)
        QShortcut(QKeySequence("["), self, lambda: self.rotate_selected(-90))
        QShortcut(QKeySequence("Х"), self, lambda: self.rotate_selected(-90))
        QShortcut(QKeySequence("]"), self, lambda: self.rotate_selected(90))
        QShortcut(QKeySequence("Ї"), self, lambda: self.rotate_selected(90))
        QShortcut(QKeySequence("Ctrl+C"), self, self.copy_selected_to_clipboard)
        QShortcut(QKeySequence("Ctrl+Shift+E"), self, self.open_export_dialog)
        QShortcut(QKeySequence("Ctrl+D"), self, self._clear_selection)
        QShortcut(QKeySequence("Delete"), self, self.trash_selected)
        QShortcut(QKeySequence("Left"), self, lambda: self.stack.currentIndex() == 1 and self._step_preview(-1))
        QShortcut(QKeySequence("Right"), self, lambda: self.stack.currentIndex() == 1 and self._step_preview(1))
        for r in range(0, 6):
            QShortcut(QKeySequence(str(r)), self, lambda rating=r: self.set_rating_selected(rating))
        for shortcut_key, lbl_key in [("6", "red"), ("7", "yellow"), ("8", "green"), ("9", "blue")]:
            QShortcut(QKeySequence(shortcut_key), self, lambda k=lbl_key: self.set_label_selected(k))

    def _apply_theme(self, key: str) -> None:
        if key not in THEMES:
            key = "graphite"
        self.theme_key = key
        self.settings.setValue("theme", key)
        _, bg, card, side, fg, muted, accent = THEMES[key]
        self.setStyleSheet(f"""
            QMainWindow, QWidget {{ background: {bg}; color: {fg}; font-family: 'Segoe UI', sans-serif; font-size: 13px; }}
            QTreeWidget, QScrollArea, QToolBar, QStatusBar {{ background: {side}; border: none; }}
            QListWidget {{ background: {bg}; border: none; padding: 8px; outline: none; }}
            QListWidget::item {{ background: {card}; border: 2px solid transparent; border-radius: 8px; padding: 6px; }}
            QListWidget::item:selected {{ border: 2px solid {accent}; background: {card}; }}
            QPushButton {{ background: {card}; color: {fg}; border: 1px solid {muted}44; border-radius: 6px; padding: 5px 10px; }}
            QPushButton:hover {{ border-color: {accent}; }}
            QPushButton:checked {{ background: {accent}; color: white; }}
            QLineEdit, QComboBox, QSpinBox {{ background: {card}; color: {fg}; border: 1px solid {muted}55; border-radius: 6px; padding: 4px 8px; }}
            QFrame#PreviewHUD {{ background: #141418; border-top: 1px solid #2b2d34; }}
        """)

    # -----------------------------------------------------------------------
    # Сайдбар (Windows диски + Обране + дерево папок)
    # -----------------------------------------------------------------------

    def _populate_sidebar(self) -> None:
        self.tree.clear()
        drives_root = QTreeWidgetItem(["ДИСКИ ТА НОСІЇ"])
        drives_root.setFlags(Qt.ItemFlag.ItemIsEnabled)
        self.tree.addTopLevelItem(drives_root)

        if os.name == "nt":
            for letter in string.ascii_uppercase:
                root = f"{letter}:\\"
                if os.path.exists(root):
                    try:
                        usage = shutil.disk_usage(root)
                        free_gb = usage.free / (1024 ** 3)
                        tot_gb = usage.total / (1024 ** 3)
                        label = f"Диск {letter}: ({free_gb:.1f} / {tot_gb:.0f} ГБ вільно)"
                    except Exception:
                        label = f"Диск {letter}:"
                    self._add_folder_node(drives_root, label, root)
        else:
            self._add_folder_node(drives_root, "Корінь /", "/")
        drives_root.setExpanded(True)

        fav_root = QTreeWidgetItem(["ОБРАНЕ"])
        fav_root.setFlags(Qt.ItemFlag.ItemIsEnabled)
        self.tree.addTopLevelItem(fav_root)
        home = Path.home()
        for title, sub in [
            ("Робочий стіл", home / "Desktop"),
            ("Зображення", home / "Pictures"),
            ("Завантаження", home / "Downloads"),
            ("Документи", home / "Documents"),
        ]:
            if sub.exists():
                self._add_folder_node(fav_root, title, str(sub))
        fav_root.setExpanded(True)

    def _add_folder_node(self, parent: QTreeWidgetItem, title: str, path: str) -> QTreeWidgetItem:
        node = QTreeWidgetItem([title])
        node.setData(0, Qt.ItemDataRole.UserRole, path)
        node.setChildIndicatorPolicy(QTreeWidgetItem.ChildIndicatorPolicy.ShowIndicator)
        parent.addChild(node)
        return node

    def _on_tree_expanded(self, item: QTreeWidgetItem) -> None:
        path = item.data(0, Qt.ItemDataRole.UserRole)
        if not path or item.childCount() > 0:
            return
        try:
            subdirs = sorted(
                [p for p in Path(path).iterdir() if p.is_dir() and not p.name.startswith(".")],
                key=lambda p: p.name.lower()
            )
            for d in subdirs[:200]:
                self._add_folder_node(item, d.name, str(d))
        except Exception:
            pass

    def _on_tree_clicked(self, item: QTreeWidgetItem) -> None:
        path = item.data(0, Qt.ItemDataRole.UserRole)
        if path and os.path.isdir(path):
            self.open_folder(Path(path))

    # -----------------------------------------------------------------------
    # Завантаження папки та фільтрація
    # -----------------------------------------------------------------------

    def choose_folder(self) -> None:
        folder = QFileDialog.getExistingDirectory(self, "Виберіть папку з фотографіями або відео")
        if folder:
            self.open_folder(Path(folder))

    def open_folder(self, folder: Path) -> None:
        self.current_folder = folder
        self.settings.setValue("lastFolder", str(folder))
        self.setWindowTitle(f"PhotoSort — {folder.name}")
        self.close_preview()
        self.items.clear()
        self.item_by_path.clear()
        self.thumb_cache.clear()

        try:
            for entry in sorted(folder.iterdir(), key=lambda p: p.name.lower()):
                if not entry.is_file():
                    continue
                ext = entry.suffix.lower()
                if ext not in ALL_MEDIA_EXTS:
                    continue
                st = entry.stat()
                mi = MediaItem(
                    path=entry,
                    size=st.st_size,
                    mtime=st.st_mtime,
                    is_video=(ext in VIDEO_EXTS),
                    is_raw=(ext in RAW_EXTS),
                    ann=read_xmp(entry),
                )
                self.items.append(mi)
                self.item_by_path[str(entry)] = mi
        except Exception as e:
            QMessageBox.warning(self, "Помилка", f"Не вдалося відкрити папку:\n{e}")

        self.refresh_grid()

    def refresh_grid(self) -> None:
        q = self.search_text.strip().lower()
        res: List[MediaItem] = []
        for it in self.items:
            if self.exact_rating is not None:
                if it.ann.rating != self.exact_rating:
                    continue
            elif self.rating_only or self.min_rating > 0:
                if it.ann.rating < max(1, self.min_rating):
                    continue
            if q and q not in it.name.lower():
                continue
            res.append(it)

        if self.rating_only or self.exact_rating is not None or self.min_rating > 0:
            res.sort(key=lambda x: (-x.ann.rating, x.name.lower()))
        else:
            res.sort(key=lambda x: x.name.lower())

        self.visible = res
        self.grid.clear()
        for it in self.visible:
            li = QListWidgetItem(self._format_caption(it))
            li.setData(Qt.ItemDataRole.UserRole, str(it.path))
            li.setTextAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignBottom)
            key = str(it.path)
            if key in self.thumb_cache:
                li.setIcon(self.thumb_cache[key])
            else:
                if it.is_video:
                    li.setIcon(self._make_video_badge(it.ext))
                else:
                    worker = ThumbWorker(it.path, self.thumb_size, it.ann.rotation, self.thumb_signals)
                    self.pool.start(worker)
            self.grid.addItem(li)

        self.status_label.setText(f"Файлів: {len(self.visible)} з {len(self.items)}")
        self._on_selection_changed()

    def _format_caption(self, it: MediaItem) -> str:
        stars = "★" * it.ann.rating if it.ann.rating > 0 else ""
        tag = "✓ " if it.ann.tagged else ""
        label_dot = ""
        if it.ann.label != "none":
            emoji_map = {"red": "🔴 ", "yellow": "🟡 ", "green": "🟢 ", "blue": "🔵 ", "purple": "🟣 "}
            label_dot = emoji_map.get(it.ann.label, "● ")
        rot = f" [{it.ann.rotation}°]" if it.ann.rotation else ""
        prefix = f"{label_dot}{tag}{stars}".strip()
        return f"{prefix}\n{it.name}{rot}" if prefix else f"{it.name}{rot}"

    def _make_video_badge(self, ext: str) -> QPixmap:
        pm = QPixmap(self.thumb_size, self.thumb_size)
        pm.fill(QColor("#202430"))
        p = QPainter(pm)
        p.setPen(QColor("#e5e7eb"))
        p.setFont(QFont("Segoe UI", 14, QFont.Weight.Bold))
        p.drawText(pm.rect(), Qt.AlignmentFlag.AlignCenter, f"▶ {ext}")
        p.end()
        return pm

    def _on_thumb_loaded(self, path_str: str, qimg: QImage) -> None:
        pm = QPixmap.fromImage(qimg)
        self.thumb_cache[path_str] = pm
        for i in range(self.grid.count()):
            li = self.grid.item(i)
            if li.data(Qt.ItemDataRole.UserRole) == path_str:
                li.setIcon(pm)
                break

    def _on_thumb_size_changed(self, val: int) -> None:
        self.thumb_size = val
        self.settings.setValue("thumbSize", val)
        self.grid.setIconSize(QSize(val, val))
        self.grid.setGridSize(QSize(val + 26, val + 52))

    def _on_search(self, text: str) -> None:
        self.search_text = text
        self.refresh_grid()

    # -----------------------------------------------------------------------
    # Виділення та рейтинги
    # -----------------------------------------------------------------------

    def selected_media(self) -> List[MediaItem]:
        out = []
        for li in self.grid.selectedItems():
            mi = self.item_by_path.get(li.data(Qt.ItemDataRole.UserRole))
            if mi:
                out.append(mi)
        return out

    def _clear_selection(self) -> None:
        self.grid.clearSelection()
        self.grid.setCurrentItem(None)
        self._on_selection_changed()

    def _on_selection_changed(self) -> None:
        sel = self.selected_media()
        if not sel:
            self.info_title.setText("Немає вибраного файлу")
            self.info_meta.setText("")
            self.chk_tag.setChecked(False)
            for b in self.star_btns:
                b.setText("☆")
            return
        if len(sel) > 1:
            self.info_title.setText(f"Вибрано файлів: {len(sel)}")
            self.info_meta.setText("")
            return
        it = sel[0]
        self.info_title.setText(it.name)
        self.chk_tag.setChecked(it.ann.tagged)
        for i, b in enumerate(self.star_btns, start=1):
            b.setText("★" if i <= it.ann.rating else "☆")
        size_mb = it.size / (1024 * 1024)
        label_title = dict((k, t) for k, t, _ in COLOR_LABELS).get(it.ann.label, "Без мітки")
        self.info_meta.setText(
            f"Тип: {it.ext}{' (RAW)' if it.is_raw else (' (Відео)' if it.is_video else '')}\n"
            f"Розмір: {size_mb:.2f} МБ\n"
            f"Мітка: {label_title}\n"
            f"Поворот: {it.ann.rotation}°"
        )

    def toggle_star_filter(self) -> None:
        if self.rating_only or self.exact_rating is not None:
            self.reset_filters()
        else:
            self.rating_only = True
            self.exact_rating = None
            self.min_rating = 1
            self.btn_star_filter.setChecked(True)
            self.refresh_grid()

    def show_only_rating(self, exact: Optional[int]) -> None:
        if exact is None:
            self.rating_only = True
            self.exact_rating = None
            self.min_rating = 1
        else:
            if self.exact_rating == exact:
                self.reset_filters()
                return
            self.rating_only = True
            self.exact_rating = exact
            self.min_rating = 0
        self.btn_star_filter.setChecked(True)
        self.refresh_grid()

    def reset_filters(self) -> None:
        self.rating_only = False
        self.exact_rating = None
        self.min_rating = 0
        self.btn_star_filter.setChecked(False)
        self.refresh_grid()

    def set_rating_selected(self, rating: int) -> None:
        sel = self.selected_media()
        if not sel:
            return
        for it in sel:
            it.ann.rating = 0 if (len(sel) == 1 and it.ann.rating == rating) else rating
            write_xmp(it.path, it.ann)
        self._update_grid_captions()
        self._on_selection_changed()
        if self.rating_only or self.exact_rating is not None:
            self.refresh_grid()

    def set_label_selected(self, label_key: str) -> None:
        sel = self.selected_media()
        if not sel:
            return
        for it in sel:
            if label_key == "none":
                it.ann.label = "none"
            elif len(sel) == 1 and it.ann.label == label_key:
                it.ann.label = "none"
            else:
                it.ann.label = label_key
            write_xmp(it.path, it.ann)
        self._update_grid_captions()
        self._on_selection_changed()

    def copy_selected_to_clipboard(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        mime = QMimeData()
        mime.setUrls([QUrl.fromLocalFile(str(it.path)) for it in sel])
        QApplication.clipboard().setMimeData(mime)
        self.status_label.setText(f"Скопійовано у буфер обміну: {len(sel)}")

    def toggle_zoom_preview(self) -> None:
        if self.stack.currentIndex() != 1:
            return
        if self.zoom_view._zoom > 1.05:
            self.zoom_view.fit_to_view()
        else:
            self.zoom_view.set_zoom(2.5)

    def open_certificate_dialog(self) -> None:
        CertificateDialog(self).exec()

    def toggle_tag_selected(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        all_tagged = all(x.ann.tagged for x in sel)
        for it in sel:
            it.ann.tagged = not all_tagged
            write_xmp(it.path, it.ann)
        self._update_grid_captions()
        self._on_selection_changed()

    def rotate_selected(self, delta: int) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        if not sel:
            return
        for it in sel:
            it.ann.rotation = (it.ann.rotation + delta) % 360
            write_xmp(it.path, it.ann)
            self.thumb_cache.pop(str(it.path), None)
        self.refresh_grid()
        if self.stack.currentIndex() == 1:
            self._load_preview_current()

    def reset_rotation_selected(self) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        for it in sel:
            it.ann.rotation = 0
            write_xmp(it.path, it.ann)
            self.thumb_cache.pop(str(it.path), None)
        self.refresh_grid()
        if self.stack.currentIndex() == 1:
            self._load_preview_current()

    def _update_grid_captions(self) -> None:
        for i in range(self.grid.count()):
            li = self.grid.item(i)
            mi = self.item_by_path.get(li.data(Qt.ItemDataRole.UserRole))
            if mi:
                li.setText(self._format_caption(mi))

    # -----------------------------------------------------------------------
    # Повноекранний перегляд
    # -----------------------------------------------------------------------

    def toggle_preview(self) -> None:
        if self.stack.currentIndex() == 1:
            self.close_preview()
        else:
            self.open_preview()

    def open_preview(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        if sel[0].is_video:
            if os.name == "nt":
                os.startfile(str(sel[0].path))
            return
        self.stack.setCurrentIndex(1)
        self._load_preview_current()

    def close_preview(self) -> None:
        self.stack.setCurrentIndex(0)

    def _on_escape(self) -> None:
        if self.stack.currentIndex() == 1:
            if self.zoom_view._zoom > 1.05:
                self.zoom_view.fit_to_view()
            else:
                self.close_preview()

    def _step_preview(self, delta: int) -> None:
        if not self.visible:
            return
        row = self.grid.currentRow()
        if row < 0:
            row = 0
        nxt = max(0, min(len(self.visible) - 1, row + delta))
        self.grid.setCurrentRow(nxt)
        self._load_preview_current()

    def _load_preview_current(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        it = sel[0]
        idx = self.grid.currentRow() + 1
        self.hud_name.setText(f"{it.name}   ({idx} / {len(self.visible)})")
        img = load_pil_image(it.path, max_side=2800, fast_raw=True)
        if img is not None:
            pm = pil_to_qpixmap(img, rotation=it.ann.rotation)
            self.zoom_view.set_pixmap(pm, reset=True)

    def _on_zoom_changed(self, z: float) -> None:
        self.hud_zoom.setText(f"{int(round(z * 100))}%" if z > 1.03 else "Вмістити")

    # -----------------------------------------------------------------------
    # Контекстне меню (Сітка + Перегляд)
    # -----------------------------------------------------------------------

    def _show_grid_context_menu(self, pos) -> None:
        self._show_context_menu(self.grid.mapToGlobal(pos))

    def _show_preview_context_menu(self, pos) -> None:
        self._show_context_menu(self.zoom_view.mapToGlobal(pos))

    def _show_context_menu(self, global_pos) -> None:
        sel = self.selected_media()
        if not sel:
            return
        menu = QMenu(self)
        m_rate = menu.addMenu("Вибрати за рейтингом")
        m_rate.addAction("Усі з зірочками", lambda: self.show_only_rating(None))
        for r in range(5, 0, -1):
            m_rate.addAction("★" * r, lambda rating=r: self.show_only_rating(rating))
        if self.rating_only or self.exact_rating is not None:
            m_rate.addSeparator()
            m_rate.addAction("Показати всі файли", self.reset_filters)
        menu.addSeparator()
        menu.addAction("Копіювати у буфер (Ctrl+C)", self.copy_selected_to_clipboard)
        menu.addAction("Копіювати в папку…", lambda: self.transfer_dialog(move=False))
        menu.addAction("Перемістити в папку…", lambda: self.transfer_dialog(move=True))
        menu.addAction("Експортувати фото…", self.open_export_dialog)
        menu.addSeparator()
        m_label = menu.addMenu("Кольорова мітка")
        for key, title, _ in COLOR_LABELS:
            if key == "purple":
                continue
            m_label.addAction(title, lambda k=key: self.set_label_selected(k))
        menu.addAction("Повернути ліворуч 90°", lambda: self.rotate_selected(-90))
        menu.addAction("Повернути праворуч 90°", lambda: self.rotate_selected(90))
        menu.addAction("Позначити / зняти позначку (T)", self.toggle_tag_selected)
        menu.addSeparator()
        menu.addAction("Показати у Провіднику", self.reveal_in_explorer)
        menu.addAction("Перемістити у Кошик", self.trash_selected)
        menu.exec(global_pos)

    # -----------------------------------------------------------------------
    # Переміщення / Копіювання з діалогом конфліктів та прогрес-баром %
    # -----------------------------------------------------------------------

    def _on_files_dropped(self, paths: List[str], dest_dir: str, move: bool) -> None:
        self._run_transfer([Path(p) for p in paths], Path(dest_dir), move=move)

    def transfer_dialog(self, move: bool) -> None:
        sel = self.selected_media()
        if not sel:
            return
        title = "Перемістити у папку" if move else "Копіювати у папку"
        dest = QFileDialog.getExistingDirectory(self, title)
        if dest:
            self._run_transfer([x.path for x in sel], Path(dest), move=move)

    def _run_transfer(self, sources: List[Path], dest: Path, move: bool) -> None:
        if self.busy:
            QMessageBox.information(self, "Зачекайте", "Попередня операція ще виконується.")
            return

        plan: List[Tuple[Path, Path, bool]] = []
        reserved = set()
        apply_all: Optional[str] = None

        def unique_path(name: str) -> Path:
            base = Path(name).stem
            ext = Path(name).suffix
            cand = dest / name
            n = 1
            while cand.exists() or str(cand).lower() in reserved:
                cand = dest / f"{base}-{n}{ext}"
                n += 1
            return cand

        conflicts = sum(1 for s in sources if not (move and s.parent == dest) and (dest / s.name).exists())
        remaining = conflicts

        for src in sources:
            if move and src.parent == dest:
                continue
            target = dest / src.name
            if not target.exists() and str(target).lower() not in reserved:
                reserved.add(str(target).lower())
                plan.append((src, target, False))
                continue

            remaining = max(0, remaining - 1)
            if apply_all:
                choice = apply_all
                new_name = unique_path(src.name).name
            else:
                dlg = ConflictDialog(src.name, dest.name, unique_path(src.name).name, remaining, self)
                dlg.exec()
                choice = dlg.choice
                new_name = dlg.new_name
                if dlg.apply_all and choice in ("replace", "duplicate", "skip"):
                    apply_all = choice
                elif dlg.apply_all and choice == "rename":
                    apply_all = "duplicate"

            if choice == "cancel":
                return
            elif choice == "skip":
                continue
            elif choice == "replace":
                reserved.add(str(target).lower())
                plan.append((src, target, True))
            elif choice == "duplicate":
                u = unique_path(src.name)
                reserved.add(str(u).lower())
                plan.append((src, u, False))
            elif choice == "rename":
                u = unique_path(new_name or src.name)
                reserved.add(str(u).lower())
                plan.append((src, u, False))

        if not plan:
            return

        self.busy = True
        self.progress_bar.setRange(0, len(plan))
        self.progress_bar.setValue(0)
        self.progress_bar.setVisible(True)
        self.progress_pct.setText("0%")
        self.progress_pct.setVisible(True)
        verb = "Переміщення" if move else "Копіювання"
        self.pool.start(TransferWorker(plan, move, verb, dest.name, self.transfer_signals))

    def open_export_dialog(self) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        if not sel:
            sel = [x for x in self.visible if not x.is_video]
        if not sel:
            QMessageBox.information(self, "Експорт", "Немає фото для експорту.")
            return
        dlg = ExportDialog(len(sel), self)
        if dlg.exec() != QDialog.DialogCode.Accepted:
            return
        dest = QFileDialog.getExistingDirectory(self, "Оберіть папку для збереження експорту")
        if not dest:
            return
        self.busy = True
        self.progress_bar.setRange(0, len(sel))
        self.progress_bar.setValue(0)
        self.progress_bar.setVisible(True)
        self.progress_pct.setText("0%")
        self.progress_pct.setVisible(True)
        self.pool.start(
            ExportWorker(sel, Path(dest), dlg.fmt_combo.currentText(), dlg.selected_max_px(), dlg.quality_spin.value(), self.transfer_signals)
        )

    def _on_op_progress(self, done: int, total: int, verb: str) -> None:
        self.progress_bar.setValue(done)
        pct = int(round((done / max(1, total)) * 100))
        self.progress_pct.setText(f"{pct}%")
        self.status_label.setText(f"{verb}: {pct}% ({done} з {total})")

    def _on_op_finished(self, ok: int, failed: int, total: int, dest_name: str) -> None:
        self.busy = False
        self.progress_bar.setVisible(False)
        self.progress_pct.setVisible(False)
        self.status_label.setText(f"Готово: {ok} з {total} → {dest_name}" + (f" (помилок: {failed})" if failed else ""))
        if self.current_folder:
            self.open_folder(self.current_folder)

    def reveal_in_explorer(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        p = str(sel[0].path)
        if os.name == "nt":
            subprocess.Popen(["explorer", f"/select,{p}"])
        elif sys.platform == "darwin":
            subprocess.Popen(["open", "-R", p])

    def trash_selected(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        reply = QMessageBox.question(self, "У Кошик", f"Перемістити {len(sel)} файлів у Кошик?")
        if reply != QMessageBox.StandardButton.Yes:
            return
        for it in sel:
            try:
                if send2trash is not None:
                    send2trash(str(it.path))
                else:
                    it.path.unlink()
            except Exception:
                pass
        if self.current_folder:
            self.open_folder(self.current_folder)


def main() -> None:
    if os.name == "nt":
        try:
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID(APP_ID)
        except Exception:
            pass

    QGuiApplication.setHighDpiScaleFactorRoundingPolicy(
        Qt.HighDpiScaleFactorRoundingPolicy.PassThrough
    )
    app = QApplication(sys.argv)
    app.setApplicationName("PhotoSort")
    app.setApplicationVersion(APP_VERSION)

    icon_path = resource_path("assets/PhotoSort.ico")
    if icon_path.exists():
        app.setWindowIcon(QIcon(str(icon_path)))

    initial_folder: Optional[Path] = None
    if len(sys.argv) > 1:
        arg_path = Path(sys.argv[1]).expanduser()
        if arg_path.is_dir():
            initial_folder = arg_path
        elif arg_path.is_file():
            initial_folder = arg_path.parent

    win = PhotoSortWindow(initial_folder=initial_folder)
    win.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
