#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
PhotoSort для Windows (PySide6 / Qt6)
Інтерфейс та функціонал у стилі macOS PhotoSort:
- Векторні HiDPI-іконки (без зламаних символів/емодзі на Windows 10/11)
- Верхня панель: перемикач режимів (Сітка / Перегляд / Конвертація),
  сортування, фільтр рейтингу, масштаб, поворот, дії, тема, поділитися, інспектор, пошук
- Лівий сайдбар: диски з кольоровими бейджами та вільним місцем, Обране, Drag & Drop
- Кастомні картки сітки з клікабельним чекбоксом позначки, зірочками та бейджем формату
- Повноекранний перегляд із плаваючою панеллю (HUD), плавним зумом і EXIF
- Права панель інформації з EXIF, IPTC, фільтром рейтингу, швидким надсиланням і редакторами
- Нижній статус-бар із діями для позначених файлів та прогрес-баром %
- Локальний сертифікат Authenticode + підтримка Intel/AMD x64 і ARM64 (fallback для RAW)
"""

from __future__ import annotations

import os
import re
import sys
import json
import math
import time
import ctypes
import shutil
import string
import platform
import threading
import subprocess
from collections import OrderedDict
from datetime import datetime
from io import BytesIO
from pathlib import Path
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple
from xml.sax.saxutils import escape as xml_escape, unescape as xml_unescape

from PySide6.QtCore import (
    Qt, QSize, QRect, QRectF, QPoint, QPointF, QRunnable, QThreadPool,
    QObject, Signal, QUrl, QMimeData, QSettings, QEvent, QTimer, QLocale,
    QVariantAnimation, QEasingCurve
)
from PySide6.QtGui import (
    QGuiApplication, QPixmap, QImage, QIcon, QColor, QPainter, QPainterPath,
    QPen, QBrush, QFont, QFontMetrics, QKeySequence, QShortcut, QKeyEvent,
    QDrag, QWheelEvent, QPolygonF
)
from PySide6.QtWidgets import (
    QApplication, QMainWindow, QWidget, QVBoxLayout, QHBoxLayout, QGridLayout,
    QSplitter, QTreeWidget, QTreeWidgetItem, QListWidget, QListWidgetItem,
    QLabel, QPushButton, QToolButton, QLineEdit, QSlider, QComboBox,
    QProgressBar, QFileDialog, QMessageBox, QDialog, QDialogButtonBox,
    QCheckBox, QMenu, QStackedWidget, QGraphicsView, QGraphicsScene,
    QGraphicsPixmapItem, QFrame, QSpinBox, QFormLayout, QScrollArea,
    QSizePolicy, QAbstractItemView, QStyledItemDelegate, QStyleOptionViewItem,
    QStyle, QInputDialog, QTextEdit, QButtonGroup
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
APP_AUTHOR_UK = "Володимир Яковлєв"
APP_AUTHOR_EN = "Volodymyr Yakovliev"
CURRENT_LANG = "uk"


def tr(uk: str, en: str) -> str:
    return en if CURRENT_LANG == "en" else uk


def theme_title(key: str) -> str:
    uk_en = {
        "graphite": ("Графіт", "Graphite"),
        "slate": ("Сіра студія", "Slate Studio"),
        "light": ("Світла", "Light"),
        "warm": ("Теплий камінь", "Warm Stone"),
        "midnight": ("Холодний сланець", "Midnight Slate"),
    }
    pair = uk_en.get(key)
    return tr(pair[0], pair[1]) if pair else key


def label_title(key: str) -> str:
    uk_en = {
        "none": ("Без мітки", "No Label"),
        "red": ("Червона", "Red"),
        "yellow": ("Жовта", "Yellow"),
        "green": ("Зелена", "Green"),
        "blue": ("Синя", "Blue"),
        "purple": ("Фіолетова", "Purple"),
    }
    pair = uk_en.get(key)
    return tr(pair[0], pair[1]) if pair else key


def sort_title(key: str) -> str:
    uk_en = {
        "capture_date": ("Дата зйомки", "Capture Date"),
        "name": ("Ім'я файлу", "File Name"),
        "mod_date": ("Дата зміни", "Date Modified"),
        "size": ("Розмір файлу", "File Size"),
        "rating": ("Рейтинг", "Rating"),
        "label": ("Кольорова мітка", "Color Label"),
        "type": ("Тип файлу", "File Type"),
        "tagged_first": ("Позначені спершу", "Tagged First"),
    }
    pair = uk_en.get(key)
    return tr(pair[0], pair[1]) if pair else key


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


# ---------------------------------------------------------------------------
# Формати, мітки, теми (1:1 з macOS Sources/PhotoSort/Themes.swift)
# ---------------------------------------------------------------------------

RAW_EXTS = {
    ".cr3", ".cr2", ".crw", ".nef", ".nrw", ".arw", ".srf", ".sr2",
    ".dng", ".raf", ".orf", ".rw2", ".pef", ".ptx", ".srw", ".x3f",
    ".erf", ".mef", ".mos", ".mrw", ".3fr", ".fff", ".iiq", ".rwl",
    ".dcr", ".kdc", ".gpr"
}
IMAGE_EXTS = {
    ".jpg", ".jpeg", ".jpe", ".jfif", ".png", ".heic", ".heif", ".hif",
    ".avif", ".webp", ".tif", ".tiff", ".bmp", ".gif", ".jp2", ".psd"
}
VIDEO_EXTS = {
    ".mp4", ".mov", ".m4v", ".avi", ".mkv", ".mts", ".m2ts", ".ts",
    ".webm", ".wmv", ".3gp", ".mpg", ".mpeg", ".flv", ".ogv", ".mxf"
}
ALL_MEDIA_EXTS = RAW_EXTS | IMAGE_EXTS | VIDEO_EXTS

COLOR_LABELS = [
    ("none", "Без мітки", None),
    ("red", "Червона", "#ff453a"),
    ("yellow", "Жовта", "#ffd60a"),
    ("green", "Зелена", "#32d74b"),
    ("blue", "Синя", "#0a84ff"),
    ("purple", "Фіолетова", "#bf5af2"),
]
LABEL_COLOR_MAP = {k: c for k, _, c in COLOR_LABELS}

# key: (title, grid_bg, card_bg, side_bg, fg, muted, accent, is_light)
THEMES = {
    "graphite": ("Графіт", "#17181b", "#26282c", "#202226", "#f2f3f5", "#9aa0ab", "#3d8cf5", False),
    "slate": ("Сіра студія", "#252930", "#353942", "#2d3139", "#f4f6f9", "#a4adb9", "#5ca3fa", False),
    "light": ("Світла", "#f3f5f8", "#ffffff", "#e9edf2", "#14181f", "#5b6472", "#2979eb", True),
    "warm": ("Теплий камінь", "#241f1a", "#383028", "#302822", "#f5f2ee", "#b2a495", "#e09447", False),
    "midnight": ("Холодний сланець", "#101726", "#1e283b", "#172031", "#eef3fb", "#8fa1be", "#57adff", False),
}

SORT_KEYS = [
    ("capture_date", "Дата зйомки"),
    ("name", "Ім'я файлу"),
    ("mod_date", "Дата зміни"),
    ("size", "Розмір файлу"),
    ("rating", "Рейтинг"),
    ("label", "Кольорова мітка"),
    ("type", "Тип файлу"),
    ("tagged_first", "Позначені спершу"),
]


def fmt_size(b: int) -> str:
    if b < 1024:
        return f"{b} {tr('Б', 'B')}"
    if b < 1024 ** 2:
        val = f"{b / 1024:.1f}"
        return f"{val.replace('.', ',') if CURRENT_LANG == 'uk' else val} {tr('КБ', 'KB')}"
    if b < 1024 ** 3:
        val = f"{b / (1024 ** 2):.1f}"
        return f"{val.replace('.', ',') if CURRENT_LANG == 'uk' else val} {tr('МБ', 'MB')}"
    val = f"{b / (1024 ** 3):.2f}"
    return f"{val.replace('.', ',') if CURRENT_LANG == 'uk' else val} {tr('ГБ', 'GB')}"


def fmt_date(ts: float) -> str:
    try:
        dt = datetime.fromtimestamp(ts)
        if CURRENT_LANG == "en":
            return dt.strftime("%b %d, %Y, %H:%M:%S")
        months = [
            "січ.", "лют.", "бер.", "квіт.", "трав.", "черв.",
            "лип.", "серп.", "вер.", "жовт.", "лист.", "груд."
        ]
        return f"{dt.day} {months[dt.month - 1]} {dt.year} р., {dt:%H:%M:%S}"
    except Exception:
        return ""


def _ratio_to_float(val) -> Optional[float]:
    try:
        if val is None:
            return None
        if isinstance(val, (tuple, list)) and len(val) == 2:
            num, den = float(val[0]), float(val[1])
            return num / den if den != 0 else None
        return float(val)
    except Exception:
        return None


# ---------------------------------------------------------------------------
# Векторні HiDPI-іконки (QPainter — працюють однаково чітко на будь-якому Win)
# ---------------------------------------------------------------------------

def _new_icon_canvas(size: int = 18) -> Tuple[QPixmap, QPainter]:
    dpr = 2
    pm = QPixmap(size * dpr, size * dpr)
    pm.fill(Qt.GlobalColor.transparent)
    pm.setDevicePixelRatio(dpr)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
    return pm, p


def make_star_pixmap(filled: bool, size: int = 14, color_hex: str = "#f59e0b") -> QPixmap:
    pm, p = _new_icon_canvas(size)
    cx = cy = size / 2.0
    outer = size * 0.44
    inner = outer * 0.44
    pts = []
    for i in range(10):
        ang = math.radians(-90 + i * 36)
        r = outer if i % 2 == 0 else inner
        pts.append(QPointF(cx + math.cos(ang) * r, cy + math.sin(ang) * r))
    poly = QPolygonF(pts)
    c = QColor(color_hex)
    if filled:
        p.setPen(QPen(c, 0.9, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
        p.setBrush(QBrush(c))
    else:
        p.setPen(QPen(c, 1.15, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
        p.setBrush(Qt.BrushStyle.NoBrush)
    p.drawPolygon(poly)
    p.end()
    return pm


def make_swatch_icon(hex_color: str, size: int = 14, border_hex: str = "#6b7280") -> QIcon:
    pm, p = _new_icon_canvas(size)
    p.setPen(QPen(QColor(border_hex), 1.0))
    p.setBrush(QBrush(QColor(hex_color)))
    p.drawEllipse(QRectF(1.5, 1.5, size - 3.0, size - 3.0))
    p.end()
    return QIcon(pm)


def make_icon(name: str, color_hex: str = "#e5e7eb", size: int = 18) -> QIcon:
    pm, p = _new_icon_canvas(size)
    col = QColor(color_hex)
    pen = QPen(col, 1.55, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin)
    p.setPen(pen)
    p.setBrush(Qt.BrushStyle.NoBrush)
    s = float(size)

    if name == "sidebar_left":
        p.drawRoundedRect(QRectF(2.2, 3.2, s - 4.4, s - 6.4), 2.5, 2.5)
        p.drawLine(QPointF(s * 0.36, 3.5), QPointF(s * 0.36, s - 3.5))
        p.drawLine(QPointF(4.2, 6.8), QPointF(s * 0.36 - 1.6, 6.8))
        p.drawLine(QPointF(4.2, 9.6), QPointF(s * 0.36 - 1.6, 9.6))

    elif name == "sidebar_right":
        p.drawRoundedRect(QRectF(2.2, 3.2, s - 4.4, s - 6.4), 2.5, 2.5)
        p.drawLine(QPointF(s * 0.64, 3.5), QPointF(s * 0.64, s - 3.5))
        p.drawLine(QPointF(s * 0.64 + 1.6, 6.8), QPointF(s - 4.2, 6.8))
        p.drawLine(QPointF(s * 0.64 + 1.6, 9.6), QPointF(s - 4.2, 9.6))

    elif name == "folder":
        path = QPainterPath()
        path.moveTo(2.2, 5.2)
        path.lineTo(7.2, 5.2)
        path.lineTo(9.0, 7.0)
        path.lineTo(s - 2.2, 7.0)
        path.lineTo(s - 2.2, s - 3.5)
        path.lineTo(2.2, s - 3.5)
        path.closeSubpath()
        p.drawPath(path)

    elif name == "folder_plus":
        path = QPainterPath()
        path.moveTo(2.2, 5.2)
        path.lineTo(7.0, 5.2)
        path.lineTo(8.8, 7.0)
        path.lineTo(s - 2.2, 7.0)
        path.lineTo(s - 2.2, s - 3.5)
        path.lineTo(2.2, s - 3.5)
        path.closeSubpath()
        p.drawPath(path)
        p.drawLine(QPointF(s * 0.5, 9.2), QPointF(s * 0.5, s - 5.4))
        p.drawLine(QPointF(s * 0.5 - 2.1, (9.2 + s - 5.4) / 2), QPointF(s * 0.5 + 2.1, (9.2 + s - 5.4) / 2))

    elif name == "sdcard":
        path = QPainterPath()
        path.moveTo(6.2, 2.5)
        path.lineTo(s - 3.6, 2.5)
        path.lineTo(s - 3.6, s - 2.5)
        path.lineTo(3.6, s - 2.5)
        path.lineTo(3.6, 5.4)
        path.closeSubpath()
        p.drawPath(path)
        for x in (6.5, 9.0, 11.5):
            p.drawLine(QPointF(x, 5.2), QPointF(x, 8.0))

    elif name == "grid":
        for gx in (3.0, s * 0.5 + 1.0):
            for gy in (3.0, s * 0.5 + 1.0):
                p.drawRoundedRect(QRectF(gx, gy, s * 0.5 - 4.0, s * 0.5 - 4.0), 1.3, 1.3)

    elif name == "photo":
        p.drawRoundedRect(QRectF(2.2, 3.6, s - 4.4, s - 7.2), 2.0, 2.0)
        p.setBrush(QBrush(col))
        p.drawEllipse(QRectF(5.2, 6.2, 2.4, 2.4))
        p.setBrush(Qt.BrushStyle.NoBrush)
        m = QPainterPath()
        m.moveTo(3.0, s - 4.4)
        m.lineTo(7.5, s * 0.56)
        m.lineTo(10.6, s * 0.68)
        m.lineTo(13.2, s * 0.50)
        m.lineTo(s - 2.8, s - 4.4)
        p.drawPath(m)

    elif name == "convert":
        p.drawArc(QRectF(3.2, 3.2, s - 6.4, s - 6.4), 35 * 16, 130 * 16)
        p.drawArc(QRectF(3.2, 3.2, s - 6.4, s - 6.4), 215 * 16, 130 * 16)
        p.drawLine(QPointF(s - 3.6, 5.2), QPointF(s - 3.2, 8.2))
        p.drawLine(QPointF(s - 3.2, 8.2), QPointF(s - 6.2, 7.6))
        p.drawLine(QPointF(3.6, s - 5.2), QPointF(3.2, s - 8.2))
        p.drawLine(QPointF(3.2, s - 8.2), QPointF(6.2, s - 7.6))

    elif name == "subfolders":
        p.drawRoundedRect(QRectF(2.6, 2.8, s - 7.6, s - 8.6), 1.6, 1.6)
        p.drawLine(QPointF(5.2, s - 3.6), QPointF(s - 3.2, s - 3.6))
        p.drawLine(QPointF(s - 3.2, s - 3.6), QPointF(s - 3.2, 5.4))

    elif name == "sort":
        p.drawLine(QPointF(6.0, 4.0), QPointF(6.0, s - 4.0))
        p.drawLine(QPointF(3.6, 6.4), QPointF(6.0, 3.8))
        p.drawLine(QPointF(8.4, 6.4), QPointF(6.0, 3.8))
        p.drawLine(QPointF(s - 6.0, 4.0), QPointF(s - 6.0, s - 4.0))
        p.drawLine(QPointF(s - 8.4, s - 6.4), QPointF(s - 6.0, s - 3.8))
        p.drawLine(QPointF(s - 3.6, s - 6.4), QPointF(s - 6.0, s - 3.8))

    elif name in ("star", "star_fill"):
        p.end()
        return QIcon(make_star_pixmap(name == "star_fill", size=size, color_hex=color_hex))

    elif name in ("filter", "filter_fill"):
        p.drawEllipse(QRectF(2.3, 2.3, s - 4.6, s - 4.6))
        if name == "filter_fill":
            p.setBrush(QBrush(col))
            p.drawEllipse(QRectF(2.8, 2.8, s - 5.6, s - 5.6))
            p.setPen(QPen(QColor("#18191c"), 1.5, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        p.drawLine(QPointF(5.6, 7.2), QPointF(s - 5.6, 7.2))
        p.drawLine(QPointF(7.0, 9.6), QPointF(s - 7.0, 9.6))
        p.drawLine(QPointF(8.2, 12.0), QPointF(s - 8.2, 12.0))

    elif name == "rotate_left":
        p.drawArc(QRectF(3.4, 3.8, s - 6.8, s - 6.8), 110 * 16, -290 * 16)
        p.drawLine(QPointF(4.2, 4.2), QPointF(4.2, 7.6))
        p.drawLine(QPointF(4.2, 7.6), QPointF(7.6, 7.6))

    elif name == "rotate_right":
        p.drawArc(QRectF(3.4, 3.8, s - 6.8, s - 6.8), 70 * 16, 290 * 16)
        p.drawLine(QPointF(s - 4.2, 4.2), QPointF(s - 4.2, 7.6))
        p.drawLine(QPointF(s - 4.2, 7.6), QPointF(s - 7.6, 7.6))

    elif name == "wand":
        p.drawLine(QPointF(4.0, s - 4.0), QPointF(s - 5.0, 5.0))
        p.setPen(QPen(col, 1.25, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        for cx, cy, r in ((s - 4.2, 4.2, 1.8), (5.5, 5.5, 1.3), (s - 4.5, 11.2, 1.2)):
            p.drawLine(QPointF(cx - r, cy), QPointF(cx + r, cy))
            p.drawLine(QPointF(cx, cy - r), QPointF(cx, cy + r))

    elif name == "more":
        p.drawEllipse(QRectF(2.3, 2.3, s - 4.6, s - 4.6))
        p.setBrush(QBrush(col))
        p.setPen(Qt.PenStyle.NoPen)
        for dx in (-3.6, 0.0, 3.6):
            p.drawEllipse(QPointF(s / 2 + dx, s / 2), 1.1, 1.1)

    elif name == "palette":
        p.drawEllipse(QRectF(2.4, 2.4, s - 4.8, s - 4.8))
        p.setPen(Qt.PenStyle.NoPen)
        for cx, cy, ch in (
            (6.8, 7.0, "#ff453a"),
            (11.2, 6.8, "#ffd60a"),
            (6.4, 11.4, "#32d74b"),
            (10.8, 11.8, "#0a84ff"),
        ):
            p.setBrush(QBrush(QColor(ch)))
            p.drawEllipse(QPointF(cx, cy), 1.45, 1.45)

    elif name == "share":
        path = QPainterPath()
        path.moveTo(s - 2.6, 3.0)
        path.lineTo(2.4, 8.6)
        path.lineTo(8.1, 10.6)
        path.lineTo(10.1, s - 2.6)
        path.closeSubpath()
        p.drawPath(path)
        p.drawLine(QPointF(s - 2.8, 3.2), QPointF(8.1, 10.6))

    elif name == "share_up":
        p.drawRoundedRect(QRectF(3.6, 7.4, s - 7.2, s - 10.2), 1.8, 1.8)
        p.drawLine(QPointF(s / 2, 2.8), QPointF(s / 2, 11.2))
        p.drawLine(QPointF(s / 2 - 2.8, 5.6), QPointF(s / 2, 2.8))
        p.drawLine(QPointF(s / 2 + 2.8, 5.6), QPointF(s / 2, 2.8))

    elif name == "export_down":
        p.drawRoundedRect(QRectF(3.6, 7.4, s - 7.2, s - 10.2), 1.8, 1.8)
        p.drawLine(QPointF(s / 2, 2.8), QPointF(s / 2, 11.2))
        p.drawLine(QPointF(s / 2 - 2.8, 8.4), QPointF(s / 2, 11.2))
        p.drawLine(QPointF(s / 2 + 2.8, 8.4), QPointF(s / 2, 11.2))

    elif name == "copy":
        p.drawRoundedRect(QRectF(5.8, 5.8, s - 8.8, s - 8.8), 1.6, 1.6)
        p.drawLine(QPointF(3.2, 11.8), QPointF(3.2, 3.2))
        p.drawLine(QPointF(3.2, 3.2), QPointF(11.8, 3.2))

    elif name == "trash":
        p.drawLine(QPointF(3.4, 5.2), QPointF(s - 3.4, 5.2))
        p.drawLine(QPointF(7.0, 3.2), QPointF(s - 7.0, 3.2))
        p.drawRoundedRect(QRectF(4.8, 5.2, s - 9.6, s - 7.8), 1.5, 1.5)
        p.drawLine(QPointF(7.8, 8.0), QPointF(7.8, s - 5.2))
        p.drawLine(QPointF(s - 7.8, 8.0), QPointF(s - 7.8, s - 5.2))

    elif name == "zoom_in":
        p.drawEllipse(QRectF(3.0, 3.0, s - 8.0, s - 8.0))
        p.drawLine(QPointF(s - 5.8, s - 5.8), QPointF(s - 2.6, s - 2.6))
        mid = (3.0 + s - 5.0) / 2.0
        p.drawLine(QPointF(mid - 2.3, mid), QPointF(mid + 2.3, mid))
        p.drawLine(QPointF(mid, mid - 2.3), QPointF(mid, mid + 2.3))

    elif name == "zoom_out":
        p.drawEllipse(QRectF(3.0, 3.0, s - 8.0, s - 8.0))
        p.drawLine(QPointF(s - 5.8, s - 5.8), QPointF(s - 2.6, s - 2.6))
        mid = (3.0 + s - 5.0) / 2.0
        p.drawLine(QPointF(mid - 2.3, mid), QPointF(mid + 2.3, mid))

    elif name == "close_x":
        p.drawLine(QPointF(5.0, 5.0), QPointF(s - 5.0, s - 5.0))
        p.drawLine(QPointF(s - 5.0, 5.0), QPointF(5.0, s - 5.0))

    elif name == "refresh":
        p.drawArc(QRectF(3.2, 3.2, s - 6.4, s - 6.4), 40 * 16, 290 * 16)
        p.drawLine(QPointF(s - 3.6, 3.6), QPointF(s - 3.6, 7.2))
        p.drawLine(QPointF(s - 3.6, 7.2), QPointF(s - 7.2, 7.2))

    elif name in ("drive_win", "drive_ssd", "drive_usb"):
        p.drawRoundedRect(QRectF(2.4, 5.2, s - 4.8, s - 9.0), 2.4, 2.4)
        p.setBrush(QBrush(col))
        p.setPen(Qt.PenStyle.NoPen)
        p.drawEllipse(QPointF(s - 5.6, s / 2 + 1.2), 1.1, 1.1)

    elif name == "drive_sd":
        path = QPainterPath()
        path.moveTo(5.8, 2.8)
        path.lineTo(s - 3.6, 2.8)
        path.lineTo(s - 3.6, s - 2.8)
        path.lineTo(3.6, s - 2.8)
        path.lineTo(3.6, 5.4)
        path.closeSubpath()
        p.setBrush(QBrush(col))
        p.drawPath(path)

    elif name == "home":
        path = QPainterPath()
        path.moveTo(2.4, 9.0)
        path.lineTo(s / 2, 2.8)
        path.lineTo(s - 2.4, 9.0)
        p.drawPath(path)
        p.drawLine(QPointF(4.4, 7.6), QPointF(4.4, s - 3.0))
        p.drawLine(QPointF(s - 4.4, 7.6), QPointF(s - 4.4, s - 3.0))
        p.drawLine(QPointF(4.4, s - 3.0), QPointF(s - 4.4, s - 3.0))

    elif name == "desktop":
        p.drawRoundedRect(QRectF(2.4, 3.6, s - 4.8, s - 8.4), 1.8, 1.8)
        p.drawLine(QPointF(6.2, s - 2.8), QPointF(s - 6.2, s - 2.8))

    elif name == "downloads":
        p.drawEllipse(QRectF(2.4, 2.4, s - 4.8, s - 4.8))
        p.drawLine(QPointF(s / 2, 5.4), QPointF(s / 2, s - 5.6))
        p.drawLine(QPointF(s / 2 - 2.6, s - 8.0), QPointF(s / 2, s - 5.4))
        p.drawLine(QPointF(s / 2 + 2.6, s - 8.0), QPointF(s / 2, s - 5.4))

    elif name == "documents":
        path = QPainterPath()
        path.moveTo(4.0, 2.6)
        path.lineTo(s - 6.6, 2.6)
        path.lineTo(s - 3.6, 5.6)
        path.lineTo(s - 3.6, s - 2.6)
        path.lineTo(4.0, s - 2.6)
        path.closeSubpath()
        p.drawPath(path)
        p.drawLine(QPointF(6.6, 9.0), QPointF(s - 6.4, 9.0))
        p.drawLine(QPointF(6.6, 12.0), QPointF(s - 6.4, 12.0))

    elif name == "check_on":
        p.setBrush(QBrush(col))
        p.drawRoundedRect(QRectF(2.2, 2.2, s - 4.4, s - 4.4), 3.0, 3.0)
        p.setPen(QPen(QColor("#ffffff"), 2.0, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
        p.drawLine(QPointF(5.2, s * 0.52), QPointF(s * 0.43, s - 5.2))
        p.drawLine(QPointF(s * 0.43, s - 5.2), QPointF(s - 4.8, 5.2))

    elif name == "check_off":
        p.drawRoundedRect(QRectF(2.4, 2.4, s - 4.8, s - 4.8), 3.0, 3.0)

    elif name == "fullscreen":
        l = 3.0
        p.drawLine(QPointF(2.8, 2.8 + l), QPointF(2.8, 2.8))
        p.drawLine(QPointF(2.8, 2.8), QPointF(2.8 + l, 2.8))
        p.drawLine(QPointF(s - 2.8 - l, 2.8), QPointF(s - 2.8, 2.8))
        p.drawLine(QPointF(s - 2.8, 2.8), QPointF(s - 2.8, 2.8 + l))
        p.drawLine(QPointF(2.8, s - 2.8 - l), QPointF(2.8, s - 2.8))
        p.drawLine(QPointF(2.8, s - 2.8), QPointF(2.8 + l, s - 2.8))
        p.drawLine(QPointF(s - 2.8 - l, s - 2.8), QPointF(s - 2.8, s - 2.8))
        p.drawLine(QPointF(s - 2.8, s - 2.8), QPointF(s - 2.8, s - 2.8 - l))

    elif name == "fullscreen_exit":
        m = 6.2
        p.drawLine(QPointF(2.8, m), QPointF(m, m))
        p.drawLine(QPointF(m, m), QPointF(m, 2.8))
        p.drawLine(QPointF(s - 2.8, m), QPointF(s - m, m))
        p.drawLine(QPointF(s - m, m), QPointF(s - m, 2.8))
        p.drawLine(QPointF(2.8, s - m), QPointF(m, s - m))
        p.drawLine(QPointF(m, s - m), QPointF(m, s - 2.8))
        p.drawLine(QPointF(s - 2.8, s - m), QPointF(s - m, s - m))
        p.drawLine(QPointF(s - m, s - m), QPointF(s - m, s - 2.8))

    elif name == "play":
        tri = QPolygonF([QPointF(5.0, 3.2), QPointF(s - 3.6, s / 2.0), QPointF(5.0, s - 3.2)])
        p.setBrush(QBrush(col))
        p.drawPolygon(tri)

    elif name == "pause":
        p.setBrush(QBrush(col))
        p.setPen(Qt.PenStyle.NoPen)
        p.drawRoundedRect(QRectF(4.4, 3.4, 3.0, s - 6.8), 1.0, 1.0)
        p.drawRoundedRect(QRectF(s - 7.4, 3.4, 3.0, s - 6.8), 1.0, 1.0)

    elif name == "globe":
        r = QRectF(2.6, 2.6, s - 5.2, s - 5.2)
        p.drawEllipse(r)
        p.drawEllipse(QRectF(s * 0.34, 2.6, s * 0.32, s - 5.2))
        p.drawLine(QPointF(2.8, s / 2.0), QPointF(s - 2.8, s / 2.0))

    elif name == "keyboard":
        p.drawRoundedRect(QRectF(1.8, 4.2, s - 3.6, s - 8.4), 2.2, 2.2)
        for row_y in (7.0, 9.8):
            for kx in (4.6, 7.6, 10.6, 13.4):
                p.drawPoint(QPointF(kx, row_y))
        p.drawLine(QPointF(5.5, 12.2), QPointF(s - 5.5, 12.2))

    p.end()
    return QIcon(pm)


# ---------------------------------------------------------------------------
# Моделі даних, EXIF та XMP sidecar (сумісний з macOS PhotoSort і Photo Mechanic)
# ---------------------------------------------------------------------------

@dataclass
class PhotoAnnotations:
    rating: int = 0
    label: str = "none"
    tagged: bool = False
    rotation: int = 0
    caption: str = ""
    keywords: List[str] = field(default_factory=list)
    creator: str = ""
    copyright: str = ""


@dataclass
class PhotoMeta:
    width: Optional[int] = None
    height: Optional[int] = None
    capture_date: Optional[str] = None
    capture_ts: Optional[float] = None
    make: Optional[str] = None
    model: Optional[str] = None
    lens: Optional[str] = None
    iso: Optional[int] = None
    f_number: Optional[float] = None
    exposure: Optional[float] = None
    focal_length: Optional[float] = None
    exif_orientation: Optional[int] = None

    @property
    def camera(self) -> Optional[str]:
        parts = [x.strip() for x in (self.make, self.model) if x and x.strip()]
        if not parts:
            return None
        if len(parts) == 2:
            first_word = parts[0].lower().split()[0]
            if first_word and parts[1].lower().startswith(first_word):
                return parts[1]
        return " ".join(parts)

    @property
    def dimensions(self) -> Optional[str]:
        if self.width and self.height:
            mp = (self.width * self.height) / 1_000_000.0
            return f"{self.width} × {self.height} ({mp:.1f} {tr('Мп', 'MP')})"
        return None

    @property
    def shutter_text(self) -> Optional[str]:
        if not self.exposure or self.exposure <= 0:
            return None
        u = tr("с", "s")
        if self.exposure >= 1:
            return f"{self.exposure:.0f} {u}" if self.exposure == round(self.exposure) else f"{self.exposure:.1f} {u}"
        return f"1/{max(1, int(round(1.0 / self.exposure)))} {u}"

    @property
    def exposure_line(self) -> str:
        parts = []
        if self.shutter_text:
            parts.append(self.shutter_text)
        if self.f_number:
            parts.append(f"f/{self.f_number:.1f}")
        if self.iso:
            parts.append(f"ISO {self.iso}")
        if self.focal_length:
            parts.append(f"{self.focal_length:.0f} {tr('мм', 'mm')}")
        return " · ".join(parts)


@dataclass
class MediaItem:
    path: Path
    size: int
    mtime: float
    is_video: bool
    is_raw: bool
    ann: PhotoAnnotations = field(default_factory=PhotoAnnotations)
    meta: PhotoMeta = field(default_factory=PhotoMeta)

    @property
    def name(self) -> str:
        return self.path.name

    @property
    def ext(self) -> str:
        return self.path.suffix.lstrip(".").upper()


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
            label_map = {
                "red": "red", "червона": "red",
                "yellow": "yellow", "жовта": "yellow",
                "green": "green", "зелена": "green",
                "blue": "blue", "синя": "blue",
                "purple": "purple", "фіолетова": "purple",
            }
            ann.label = label_map.get(val, "none")
        m = re.search(r'photomechanic:Tagged="(True|true|1)"', text)
        if m:
            ann.tagged = True
        m = re.search(r'photomechanic:Rotation="(-?\d+)"', text)
        if m:
            ann.rotation = int(m.group(1)) % 360
        m = re.search(r"<dc:description>\s*<rdf:Alt>\s*<rdf:li[^>]*>(.*?)</rdf:li>", text, re.S)
        if m:
            ann.caption = xml_unescape(m.group(1).strip())
        m = re.search(r"<dc:subject>\s*<rdf:Bag>(.*?)</rdf:Bag>", text, re.S)
        if m:
            ann.keywords = [xml_unescape(x.strip()) for x in re.findall(r"<rdf:li>(.*?)</rdf:li>", m.group(1), re.S) if x.strip()]
        m = re.search(r"<dc:creator>\s*<rdf:Seq>\s*<rdf:li>(.*?)</rdf:li>", text, re.S)
        if m:
            ann.creator = xml_unescape(m.group(1).strip())
        m = re.search(r"<dc:rights>\s*<rdf:Alt>\s*<rdf:li[^>]*>(.*?)</rdf:li>", text, re.S)
        if m:
            ann.copyright = xml_unescape(m.group(1).strip())
    except Exception:
        pass
    return ann


def write_xmp(media_path: Path, ann: PhotoAnnotations) -> None:
    xp = xmp_sidecar_path(media_path)
    label_str = ann.label.capitalize() if ann.label != "none" else ""
    tagged_str = "True" if ann.tagged else "False"
    extra_blocks = []
    if ann.caption:
        extra_blocks.append(
            f'   <dc:description><rdf:Alt><rdf:li xml:lang="x-default">{xml_escape(ann.caption)}</rdf:li></rdf:Alt></dc:description>'
        )
    if ann.keywords:
        kws = "".join(f"<rdf:li>{xml_escape(k)}</rdf:li>" for k in ann.keywords if k.strip())
        if kws:
            extra_blocks.append(f"   <dc:subject><rdf:Bag>{kws}</rdf:Bag></dc:subject>")
    if ann.creator:
        extra_blocks.append(
            f"   <dc:creator><rdf:Seq><rdf:li>{xml_escape(ann.creator)}</rdf:li></rdf:Seq></dc:creator>"
        )
    if ann.copyright:
        extra_blocks.append(
            f'   <dc:rights><rdf:Alt><rdf:li xml:lang="x-default">{xml_escape(ann.copyright)}</rdf:li></rdf:Alt></dc:rights>'
        )
    extra_xml = ("\n" + "\n".join(extra_blocks) + "\n") if extra_blocks else ""
    xml = f"""<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:xmp="http://ns.adobe.com/xap/1.0/"
    xmlns:dc="http://purl.org/dc/elements/1.1/"
    xmlns:photomechanic="http://ns.camerabits.com/photomechanic/1.0/"
    xmp:Rating="{ann.rating}"
    xmp:Label="{label_str}"
    photomechanic:Tagged="{tagged_str}"
    photomechanic:Rotation="{ann.rotation % 360}">{extra_xml}  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>"""
    try:
        xp.write_text(xml, encoding="utf-8")
    except Exception:
        pass


class _XmpWriteQueue:
    """Фонова черга запису XMP з об'єднанням швидких правок (не блокує UI ноутбука)."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._pending: "OrderedDict[str, Tuple[Path, PhotoAnnotations]]" = OrderedDict()
        self._event = threading.Event()
        self._thread: Optional[threading.Thread] = None

    def enqueue(self, media_path: Path, ann: PhotoAnnotations) -> None:
        snap = PhotoAnnotations(
            rating=ann.rating,
            label=ann.label,
            tagged=ann.tagged,
            rotation=ann.rotation,
            caption=ann.caption,
            keywords=list(ann.keywords),
            creator=ann.creator,
            copyright=ann.copyright,
        )
        key = str(media_path)
        with self._lock:
            self._pending[key] = (media_path, snap)
            self._pending.move_to_end(key)
            if self._thread is None or not self._thread.is_alive():
                self._thread = threading.Thread(target=self._loop, name="xmp-writer", daemon=True)
                self._thread.start()
        self._event.set()

    def _loop(self) -> None:
        while True:
            self._event.wait(timeout=5.0)
            self._event.clear()
            while True:
                with self._lock:
                    if not self._pending:
                        break
                    _, (mp, snap) = self._pending.popitem(last=False)
                write_xmp(mp, snap)


_XMP_WRITER = _XmpWriteQueue()


def write_xmp_async(media_path: Path, ann: PhotoAnnotations) -> None:
    _XMP_WRITER.enqueue(media_path, ann)


def extract_exif_from_pil(img: Image.Image) -> PhotoMeta:
    meta = PhotoMeta(width=img.width, height=img.height)
    try:
        exif = img.getexif()
        if not exif:
            return meta
        meta.make = str(exif.get(271, "")).strip() or None
        meta.model = str(exif.get(272, "")).strip() or None
        orient = exif.get(274)
        if orient is not None:
            meta.exif_orientation = int(orient)
        if hasattr(exif, "get_ifd"):
            sub = exif.get_ifd(0x8769) or {}
            if sub:
                meta.exposure = _ratio_to_float(sub.get(33434))
                meta.f_number = _ratio_to_float(sub.get(33437))
                iso_val = sub.get(34855)
                if isinstance(iso_val, (tuple, list)) and iso_val:
                    iso_val = iso_val[0]
                if iso_val is not None:
                    try:
                        meta.iso = int(iso_val)
                    except Exception:
                        pass
                meta.focal_length = _ratio_to_float(sub.get(37386))
                lens = sub.get(42036)
                if lens:
                    meta.lens = str(lens).strip().rstrip("\x00") or None
                dt_raw = sub.get(36867) or sub.get(36868) or exif.get(306)
                if dt_raw:
                    dt_s = str(dt_raw).strip().rstrip("\x00")
                    try:
                        dt = datetime.strptime(dt_s, "%Y:%m:%d %H:%M:%S")
                        meta.capture_ts = dt.timestamp()
                        meta.capture_date = fmt_date(meta.capture_ts)
                    except Exception:
                        meta.capture_date = dt_s
    except Exception:
        pass
    return meta


def read_exif_meta_fast(path: Path) -> PhotoMeta:
    if path.suffix.lower() in VIDEO_EXTS:
        return PhotoMeta()
    try:
        with Image.open(path) as img:
            return extract_exif_from_pil(img)
    except Exception:
        return PhotoMeta()


# ---------------------------------------------------------------------------
# Швидке завантаження прев'ю (RAW embedded thumb + Pillow)
# ---------------------------------------------------------------------------

def extract_embedded_jpeg(path: Path, max_read_bytes: int = 32 * 1024 * 1024) -> Optional[Image.Image]:
    """Pure-Python витяг найбільшого вбудованого JPEG-прев'ю з RAW (fallback для ARM64 без rawpy)."""
    try:
        with open(path, "rb") as f:
            data = f.read(max_read_bytes)
    except Exception:
        return None

    valid_markers = {0xE0, 0xE1, 0xE2, 0xE3, 0xDB, 0xC0, 0xC1, 0xC2, 0xC4, 0xDD, 0xED, 0xEE}
    best_pref_slice: Optional[Tuple[int, int, int]] = None
    best_any_slice: Optional[Tuple[int, int, int]] = None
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
                    with Image.open(BytesIO(data[start:end_pos])) as hdr:
                        if hdr.format == "JPEG":
                            area = hdr.width * hdr.height
                            if area >= 400 * 300:
                                if best_pref_slice is None or area > best_pref_slice[0]:
                                    best_pref_slice = (area, start, end_pos)
                            if best_any_slice is None or area > best_any_slice[0]:
                                best_any_slice = (area, start, end_pos)
                            found_valid = True
                            pos = end_pos
                            break
                except Exception:
                    pass
            end_search = end + 2
        if not found_valid:
            pos = start + 3

    chosen_slice = best_pref_slice if best_pref_slice is not None else best_any_slice
    if chosen_slice is None:
        return None
    _, s_idx, e_idx = chosen_slice
    try:
        with Image.open(BytesIO(data[s_idx:e_idx])) as chosen:
            chosen.load()
            orient = (chosen.getexif() or {}).get(274)
            if orient in (2, 3, 4, 5, 6, 7, 8):
                chosen = ImageOps.exif_transpose(chosen)
            return chosen.convert("RGB") if chosen.mode != "RGB" else chosen.copy()
    except Exception:
        return None


def _pick_resample(max_side: Optional[int], fast_raw: bool) -> Image.Resampling:
    if not fast_raw:
        return Image.Resampling.LANCZOS
    if max_side and max_side <= 600:
        return Image.Resampling.BILINEAR
    return Image.Resampling.BICUBIC


def load_pil_image_with_meta(
    path: Path, max_side: Optional[int] = None, fast_raw: bool = True
) -> Tuple[Optional[Image.Image], PhotoMeta]:
    ext = path.suffix.lower()
    meta = PhotoMeta()
    if ext in VIDEO_EXTS:
        return None, meta
    resample = _pick_resample(max_side, fast_raw)
    try:
        if ext in RAW_EXTS:
            if rawpy is not None:
                try:
                    with rawpy.imread(str(path)) as raw:
                        if fast_raw:
                            try:
                                thumb = raw.extract_thumb()
                                if thumb.format == rawpy.ThumbFormat.JPEG:
                                    with Image.open(BytesIO(thumb.data)) as img:
                                        meta = extract_exif_from_pil(img)
                                        if max_side:
                                            img.draft("RGB", (max_side, max_side))
                                        img.load()
                                        if meta.exif_orientation in (2, 3, 4, 5, 6, 7, 8):
                                            img = ImageOps.exif_transpose(img)
                                        if max_side:
                                            img.thumbnail((max_side, max_side), resample)
                                        return (img.convert("RGB") if img.mode not in ("RGB", "RGBA") else img.copy()), meta
                                elif thumb.format == rawpy.ThumbFormat.BITMAP:
                                    img = Image.fromarray(thumb.data)
                                    meta = PhotoMeta(width=img.width, height=img.height)
                                    if max_side:
                                        img.thumbnail((max_side, max_side), resample)
                                    return img, meta
                            except Exception:
                                pass
                        rgb = raw.postprocess(use_camera_wb=True, half_size=bool(max_side and max_side <= 1600))
                        img = Image.fromarray(rgb)
                        meta = PhotoMeta(width=img.width, height=img.height)
                        if max_side:
                            img.thumbnail((max_side, max_side), resample)
                        return img, meta
                except Exception:
                    pass
            img = extract_embedded_jpeg(path)
            if img is not None:
                meta = PhotoMeta(width=img.width, height=img.height)
                if max_side:
                    img.thumbnail((max_side, max_side), resample)
                return img, meta
            return None, meta

        with Image.open(path) as raw_img:
            meta = extract_exif_from_pil(raw_img)
            if max_side and raw_img.format == "JPEG":
                raw_img.draft("RGB", (max_side, max_side))
            raw_img.load()
            img = ImageOps.exif_transpose(raw_img) if meta.exif_orientation in (2, 3, 4, 5, 6, 7, 8) else raw_img
            if max_side:
                img.thumbnail((max_side, max_side), resample)
            has_alpha = "A" in img.getbands()
            if has_alpha:
                return (img.convert("RGBA") if img.mode != "RGBA" else img.copy()), meta
            return (img.convert("RGB") if img.mode != "RGB" else img.copy()), meta
    except Exception:
        return None, meta


def pil_to_qimage(img: Image.Image, rotation: int = 0) -> QImage:
    if rotation % 360 != 0:
        img = img.rotate(-(rotation % 360), expand=True)
    if "A" in img.getbands():
        if img.mode != "RGBA":
            img = img.convert("RGBA")
        data = img.tobytes("raw", "RGBA")
        qimg = QImage(data, img.width, img.height, img.width * 4, QImage.Format.Format_RGBA8888)
    else:
        if img.mode != "RGB":
            img = img.convert("RGB")
        data = img.tobytes("raw", "RGB")
        qimg = QImage(data, img.width, img.height, img.width * 3, QImage.Format.Format_RGB888)
    return qimg.copy()


def find_installed_editors() -> List[Tuple[str, str]]:
    """Пошук популярних фоторедакторів на Windows."""
    if os.name != "nt":
        return []
    candidates = [
        ("Adobe Photoshop", [r"C:\Program Files\Adobe\Adobe Photoshop *\Photoshop.exe"]),
        ("Adobe Lightroom Classic", [r"C:\Program Files\Adobe\Adobe Lightroom Classic\Lightroom.exe"]),
        ("Adobe Lightroom", [r"C:\Program Files\Adobe\Adobe Lightroom CC\lightroom.exe"]),
        ("Capture One", [r"C:\Program Files\Capture One\Capture One *\CaptureOne.exe"]),
        ("Affinity Photo 2", [r"C:\Program Files\Affinity\Photo 2\Photo.exe"]),
        ("GIMP", [r"C:\Program Files\GIMP 2\bin\gimp-*.exe", r"C:\Program Files\GIMP 3\bin\gimp-*.exe"]),
        ("Paint.NET", [r"C:\Program Files\paint.net\paintdotnet.exe"]),
        ("IrfanView", [r"C:\Program Files\IrfanView\i_view64.exe", r"C:\Program Files (x86)\IrfanView\i_view32.exe"]),
        ("XnView MP", [r"C:\Program Files\XnViewMP\xnviewmp.exe"]),
    ]
    found: List[Tuple[str, str]] = []
    for name, patterns in candidates:
        for pat in patterns:
            if "*" in pat:
                parent_str, _, rest = pat.partition("*")
                parent = Path(parent_str)
                if parent.exists():
                    matches = sorted(parent.glob("*" + rest), reverse=True)
                    if matches and matches[0].is_file():
                        found.append((name, str(matches[0])))
                        break
            elif Path(pat).is_file():
                found.append((name, pat))
                break
    return found


def detect_drive_style(root_path: str) -> Tuple[str, str, str]:
    """Повертає (icon_name, badge_text, color_hex) для диску Windows."""
    upper = root_path.upper()
    if os.name == "nt":
        if upper.startswith("C:"):
            return "drive_win", "WIN", "#4d94f0"
        if (Path(root_path) / "DCIM").exists():
            return "drive_sd", "SD", "#ec8f38"
        try:
            dtype = ctypes.windll.kernel32.GetDriveTypeW(root_path)
            if dtype == 2:  # DRIVE_REMOVABLE
                return "drive_usb", "USB", "#42adc7"
        except Exception:
            pass
        return "drive_ssd", "SSD", "#3dbc8f"
    return "drive_win", "DISK", "#4d94f0"


# ---------------------------------------------------------------------------
# Фонові воркери (мініатюри + EXIF, копіювання/переміщення, експорт)
# ---------------------------------------------------------------------------

class ThumbSignals(QObject):
    loaded = Signal(str, int, QImage, object)


class ThumbWorker(QRunnable):
    def __init__(self, path: Path, size: int, rotation: int, gen: int, is_stale_fn, signals: ThumbSignals):
        super().__init__()
        self.path = path
        self.size = size
        self.rotation = rotation
        self.gen = gen
        self.is_stale_fn = is_stale_fn
        self.signals = signals

    def run(self) -> None:
        if self.is_stale_fn():
            self.signals.loaded.emit(str(self.path), self.gen, QImage(), None)
            return
        img, meta = load_pil_image_with_meta(self.path, max_side=self.size, fast_raw=True)
        if self.is_stale_fn():
            self.signals.loaded.emit(str(self.path), self.gen, QImage(), None)
            return
        if img is not None:
            qimg = pil_to_qimage(img, rotation=self.rotation)
            self.signals.loaded.emit(str(self.path), self.gen, qimg, meta)
        else:
            self.signals.loaded.emit(str(self.path), self.gen, QImage(), None)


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
                dst.parent.mkdir(parents=True, exist_ok=True)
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
                img, _ = load_pil_image_with_meta(item.path, max_side=self.max_px, fast_raw=False)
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
            self.signals.progress.emit(i, total, tr("Експорт", "Export"))
        self.signals.finished.emit(ok, failed, total, self.dest.name)


# ---------------------------------------------------------------------------
class PreviewSignals(QObject):
    loaded = Signal(str, int, QImage, object)


class PreviewWorker(QRunnable):
    def __init__(self, path: Path, req_id: int, max_side: int, rotation: int, is_stale_fn, signals: PreviewSignals):
        super().__init__()
        self.path = path
        self.req_id = req_id
        self.max_side = max_side
        self.rotation = rotation
        self.is_stale_fn = is_stale_fn
        self.signals = signals

    def run(self) -> None:
        if self.is_stale_fn():
            self.signals.loaded.emit(str(self.path), self.req_id, QImage(), None)
            return
        img, meta = load_pil_image_with_meta(self.path, max_side=self.max_side, fast_raw=True)
        if self.is_stale_fn():
            self.signals.loaded.emit(str(self.path), self.req_id, QImage(), None)
            return
        if img is not None:
            qimg = pil_to_qimage(img, rotation=self.rotation)
            self.signals.loaded.emit(str(self.path), self.req_id, qimg, meta)
        else:
            self.signals.loaded.emit(str(self.path), self.req_id, QImage(), None)


# ---------------------------------------------------------------------------
# Плавний зум у точку курсора + перегортання + плавні переходи (QGraphicsView)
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
        self._pix_item.setZValue(1)
        self._scene.addItem(self._pix_item)

        self._transition_mode = "fade"
        self._trans_active = False
        self._trans_progress = 0.0
        self._trans_old_frame: Optional[QPixmap] = None
        self._trans_new_frame: Optional[QPixmap] = None

        self._fade_anim = QVariantAnimation(self)
        self._fade_anim.setDuration(650)
        self._fade_anim.setEasingCurve(QEasingCurve.Type.InOutCubic)
        self._fade_anim.setStartValue(0.0)
        self._fade_anim.setEndValue(1.0)
        self._fade_anim.valueChanged.connect(self._on_fade_step)
        self._fade_anim.finished.connect(self._on_fade_done)

        self.setBackgroundBrush(QColor("#141414"))
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        self.setTransformationAnchor(QGraphicsView.ViewportAnchor.NoAnchor)
        self.setResizeAnchor(QGraphicsView.ViewportAnchor.AnchorViewCenter)
        self.setDragMode(QGraphicsView.DragMode.NoDrag)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)

        self._zoom = 1.0
        self._fit_scale = 1.0
        self._target_zoom = 1.0
        self._zoom_anchor_scene: Optional[QPointF] = None
        self._zoom_anchor_view: Optional[QPointF] = None
        self._zoom_timer = QTimer(self)
        self._zoom_timer.setInterval(16)
        self._zoom_timer.timeout.connect(self._step_zoom_anim)
        self._zoom_last_ts = 0.0
        self._last_swipe_ts = 0.0

    def set_transition_duration(self, duration_ms: int) -> None:
        self._fade_anim.setDuration(max(150, min(3000, int(duration_ms))))

    def _compose_viewport_frame(self, pm: QPixmap) -> QPixmap:
        vw = max(1, self.viewport().width())
        vh = max(1, self.viewport().height())
        dpr = max(1.0, float(self.devicePixelRatioF()))
        pw = max(1, int(round(vw * dpr)))
        ph = max(1, int(round(vh * dpr)))
        frame = QPixmap(pw, ph)
        frame.setDevicePixelRatio(dpr)
        frame.fill(self.backgroundBrush().color())
        if not pm.isNull():
            scaled = pm.scaled(pw, ph, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation)
            scaled.setDevicePixelRatio(dpr)
            p = QPainter(frame)
            p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, True)
            tx = (vw - scaled.width() / dpr) * 0.5
            ty = (vh - scaled.height() / dpr) * 0.5
            p.drawPixmap(QPointF(tx, ty), scaled)
            p.end()
        return frame

    def _on_fade_step(self, val) -> None:
        self._trans_progress = float(val)
        self.viewport().update()

    def _on_fade_done(self) -> None:
        self._trans_active = False
        self._trans_old_frame = None
        self._trans_new_frame = None
        self._trans_progress = 1.0
        self.viewport().update()

    def drawForeground(self, painter: QPainter, rect: QRectF) -> None:
        if not self._trans_active or self._trans_old_frame is None or self._trans_new_frame is None:
            return
        painter.save()
        painter.resetTransform()
        painter.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, True)
        vw = float(self.viewport().width())
        p = max(0.0, min(1.0, self._trans_progress))
        if self._transition_mode == "slide":
            # Both frames at FULL opacity=1.0 -> zero dimming
            painter.setOpacity(1.0)
            painter.drawPixmap(QPointF(-vw * p, 0.0), self._trans_old_frame)
            painter.drawPixmap(QPointF(vw * (1.0 - p), 0.0), self._trans_new_frame)
        else:
            # Outgoing stays opaque at 1.0; incoming dissolves 0 -> 1 on top -> zero dimming & zero blur
            painter.setOpacity(1.0)
            painter.drawPixmap(QPointF(0.0, 0.0), self._trans_old_frame)
            painter.setOpacity(p)
            painter.drawPixmap(QPointF(0.0, 0.0), self._trans_new_frame)
        painter.restore()

    def set_pixmap(self, pm: QPixmap, reset: bool = True, transition: str = "none") -> None:
        self._fade_anim.stop()
        old_pm = self._pix_item.pixmap()
        if transition in ("fade", "slide") and not old_pm.isNull() and not pm.isNull() and self.viewport().width() > 2 and self.viewport().height() > 2:
            self._transition_mode = transition
            self._trans_old_frame = self._compose_viewport_frame(old_pm)
            self._trans_new_frame = self._compose_viewport_frame(pm)
            self._trans_progress = 0.0
            self._trans_active = True
            self._pix_item.setPixmap(pm)
            self._pix_item.setPos(0.0, 0.0)
            self._pix_item.setOpacity(1.0)
            self._scene.setSceneRect(QRectF(pm.rect()))
            if reset:
                self.fit_to_view()
            self.viewport().update()
            self._fade_anim.start()
            return
        self._trans_active = False
        self._trans_old_frame = None
        self._trans_new_frame = None
        self._pix_item.setPixmap(pm)
        self._pix_item.setPos(0.0, 0.0)
        self._pix_item.setOpacity(1.0)
        self._scene.setSceneRect(QRectF(pm.rect()))
        if reset:
            self.fit_to_view()
        self.viewport().update()

    def _compute_fit_scale(self) -> float:
        pm = self._pix_item.pixmap()
        if pm.isNull():
            return 1.0
        vw = max(1, self.viewport().width())
        vh = max(1, self.viewport().height())
        return min(vw / max(1, pm.width()), vh / max(1, pm.height()))

    def _apply_zoom_instant(self, z: float, anchor_scene: Optional[QPointF] = None, anchor_view: Optional[QPointF] = None) -> None:
        pm = self._pix_item.pixmap()
        if pm.isNull():
            return
        z = max(1.0, min(8.0, z))
        if z <= 1.005:
            self.resetTransform()
            self.fitInView(self._pix_item, Qt.AspectRatioMode.KeepAspectRatio)
            self._zoom = 1.0
            self._fit_scale = self._compute_fit_scale()
            self.setDragMode(QGraphicsView.DragMode.NoDrag)
            self.zoomChanged.emit(self._zoom)
            return
        scale_val = self._fit_scale * z
        t = self.transform()
        t.reset()
        t.scale(scale_val, scale_val)
        self.setTransform(t)
        if anchor_scene is not None and anchor_view is not None:
            cur_view = self.mapFromScene(anchor_scene)
            delta = cur_view - anchor_view.toPoint()
            self.horizontalScrollBar().setValue(self.horizontalScrollBar().value() + delta.x())
            self.verticalScrollBar().setValue(self.verticalScrollBar().value() + delta.y())
        self._zoom = z
        self.setDragMode(QGraphicsView.DragMode.ScrollHandDrag)
        self.zoomChanged.emit(self._zoom)

    def _step_zoom_anim(self) -> None:
        now = time.monotonic()
        dt = min(0.05, max(0.001, now - self._zoom_last_ts))
        self._zoom_last_ts = now
        alpha = 1.0 - math.exp(-dt * 16.0)
        cur = self._zoom
        nxt = cur + (self._target_zoom - cur) * alpha
        if abs(self._target_zoom - nxt) < 0.006:
            nxt = self._target_zoom
            self._zoom_timer.stop()
        self._apply_zoom_instant(nxt, self._zoom_anchor_scene, self._zoom_anchor_view)

    def animate_zoom_to(self, target: float, anchor_view_pos: Optional[QPointF] = None) -> None:
        if self._pix_item.pixmap().isNull():
            return
        clamped = max(1.0, min(8.0, float(target)))
        self._target_zoom = clamped
        if anchor_view_pos is None:
            anchor_view_pos = QPointF(self.viewport().width() / 2.0, self.viewport().height() / 2.0)
        self._zoom_anchor_view = anchor_view_pos
        self._zoom_anchor_scene = self.mapToScene(anchor_view_pos.toPoint())
        if abs(self._zoom - clamped) < 0.006:
            self._zoom_timer.stop()
            self._apply_zoom_instant(clamped, self._zoom_anchor_scene, self._zoom_anchor_view)
            return
        if not self._zoom_timer.isActive():
            self._zoom_last_ts = time.monotonic()
            self._zoom_timer.start()

    def fit_to_view(self) -> None:
        self._zoom_timer.stop()
        if self._pix_item.pixmap().isNull():
            return
        self.resetTransform()
        self.fitInView(self._pix_item, Qt.AspectRatioMode.KeepAspectRatio)
        self._fit_scale = self._compute_fit_scale()
        self._zoom = 1.0
        self._target_zoom = 1.0
        self.setDragMode(QGraphicsView.DragMode.NoDrag)
        self.zoomChanged.emit(self._zoom)

    def set_zoom(self, target: float, smooth: bool = True) -> None:
        if self._pix_item.pixmap().isNull():
            return
        if smooth:
            self.animate_zoom_to(target)
        else:
            self._zoom_timer.stop()
            self._target_zoom = max(1.0, min(8.0, float(target)))
            self._apply_zoom_instant(self._target_zoom)

    def resizeEvent(self, event) -> None:
        super().resizeEvent(event)
        if self._zoom <= 1.02:
            self.fit_to_view()
        else:
            self._fit_scale = self._compute_fit_scale()

    def wheelEvent(self, event: QWheelEvent) -> None:
        if self._pix_item.pixmap().isNull():
            return
        pd = event.pixelDelta()
        ad = event.angleDelta()
        dx = pd.x() if not pd.isNull() else ad.x()
        dy = pd.y() if not pd.isNull() else ad.y()

        if self._zoom <= 1.02 and abs(dx) > abs(dy) and abs(dx) > 15:
            now = time.monotonic()
            if now - self._last_swipe_ts > 0.28:
                self._last_swipe_ts = now
                self.swipeRequested.emit(1 if dx < 0 else -1)
            event.accept()
            return

        if dy == 0:
            return
        factor = math.exp(dy * 0.0022) if not pd.isNull() else (1.18 if dy > 0 else (1.0 / 1.18))
        base = self._target_zoom if self._zoom_timer.isActive() else self._zoom
        new_zoom = base * factor
        if new_zoom <= 1.03:
            new_zoom = 1.0
        self.animate_zoom_to(new_zoom, event.position())
        event.accept()

    def mouseDoubleClickEvent(self, event) -> None:
        if self._pix_item.pixmap().isNull():
            return
        base = self._target_zoom if self._zoom_timer.isActive() else self._zoom
        if base > 1.05:
            self.animate_zoom_to(1.0, event.position())
        else:
            self.animate_zoom_to(2.5, event.position())
        event.accept()


# ---------------------------------------------------------------------------
# Кастомна картка фото в сітці (як на скріншоті macOS PhotoSort)
# ---------------------------------------------------------------------------

ROLE_MEDIA_ITEM = Qt.ItemDataRole.UserRole + 1
ROLE_PIXMAP = Qt.ItemDataRole.UserRole + 2


class PhotoCardDelegate(QStyledItemDelegate):
    def __init__(self, win: "PhotoSortWindow", parent=None):
        super().__init__(parent)
        self.win = win
        self._star_on = make_star_pixmap(True, size=10, color_hex="#f59e0b")
        self._star_off = make_star_pixmap(False, size=10, color_hex="#6c7380")

    def sizeHint(self, option: QStyleOptionViewItem, index) -> QSize:
        s = self.win.thumb_size
        return QSize(s + 14, s + 46)

    def checkbox_rect(self, cell_rect: QRect) -> QRect:
        y = cell_rect.bottom() - 37
        return QRect(cell_rect.left() + 7, y, 16, 16)

    def paint(self, painter: QPainter, option: QStyleOptionViewItem, index) -> None:
        it: Optional[MediaItem] = index.data(ROLE_MEDIA_ITEM)
        if it is None:
            return
        _, _, card_hex, _, fg_hex, muted_hex, accent_hex, is_light = THEMES[self.win.theme_key]
        rect = option.rect.adjusted(2, 2, -2, -2)
        is_selected = bool(option.state & QStyle.StateFlag.State_Selected)
        is_focused = (self.win.grid.currentRow() == index.row()) and is_selected

        painter.save()
        painter.setRenderHint(QPainter.RenderHint.Antialiasing, True)

        # Фон картки
        card_path = QPainterPath()
        card_path.addRoundedRect(QRectF(rect), 8.0, 8.0)
        painter.fillPath(card_path, QColor(card_hex))

        # Тонування від кольорової мітки
        lbl_hex = LABEL_COLOR_MAP.get(it.ann.label)
        if lbl_hex:
            tint = QColor(lbl_hex)
            tint.setAlpha(36)
            painter.fillPath(card_path, tint)

        # Підсвітка вибору
        if is_selected:
            sel_tint = QColor(accent_hex)
            sel_tint.setAlpha(46)
            painter.fillPath(card_path, sel_tint)

        # Мініатюра (малювання без алокації нової QPixmap на кожному кадрі)
        thumb_rect = QRect(rect.left() + 6, rect.top() + 6, rect.width() - 12, rect.height() - 48)
        pm: Optional[QPixmap] = index.data(ROLE_PIXMAP)
        if pm and not pm.isNull():
            pw, ph = pm.width(), pm.height()
            tw, th = thumb_rect.width(), thumb_rect.height()
            if pw > 0 and ph > 0 and tw > 0 and th > 0:
                scale = min(tw / pw, th / ph)
                dw = max(1, int(round(pw * scale)))
                dh = max(1, int(round(ph * scale)))
                tx = thumb_rect.left() + (tw - dw) // 2
                ty = thumb_rect.top() + (th - dh) // 2
                painter.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, True)
                painter.drawPixmap(QRect(tx, ty, dw, dh), pm)
        elif it.is_video:
            painter.setPen(QColor(muted_hex))
            painter.setFont(QFont("Segoe UI", 11, QFont.Weight.DemiBold))
            painter.drawText(thumb_rect, Qt.AlignmentFlag.AlignCenter, f"▶ {it.ext}")
        else:
            painter.setPen(QColor(muted_hex))
            painter.setFont(QFont("Segoe UI", 9))
            painter.drawText(thumb_rect, Qt.AlignmentFlag.AlignCenter, "…")

        # Бейдж відео або повороту
        if it.is_video:
            pill = QRectF(thumb_rect.left() + 4, thumb_rect.bottom() - 18, 52, 16)
            painter.setBrush(QColor(0, 0, 0, 185))
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(pill, 8.0, 8.0)
            painter.setPen(QColor("#ffffff"))
            painter.setFont(QFont("Segoe UI", 8, QFont.Weight.Bold))
            painter.drawText(pill, Qt.AlignmentFlag.AlignCenter, tr("ВІДЕО", "VIDEO"))
        elif it.ann.rotation % 360 != 0:
            pill = QRectF(thumb_rect.right() - 40, thumb_rect.top() + 4, 36, 15)
            ac = QColor(accent_hex)
            ac.setAlpha(215)
            painter.setBrush(ac)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(pill, 7.5, 7.5)
            painter.setPen(QColor("#ffffff"))
            painter.setFont(QFont("Segoe UI", 8, QFont.Weight.Bold))
            painter.drawText(pill, Qt.AlignmentFlag.AlignCenter, f"{it.ann.rotation}°")

        # Рядок 1 під фото: чекбокс позначки + 5 зірок + бейдж формату
        row1_y = rect.bottom() - 35
        cb = QRectF(rect.left() + 6, row1_y, 13, 13)
        if it.ann.tagged:
            painter.setBrush(QColor(accent_hex))
            painter.setPen(QPen(QColor(accent_hex), 1.0))
            painter.drawRoundedRect(cb, 2.8, 2.8)
            painter.setPen(QPen(QColor("#ffffff"), 1.6, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
            painter.drawLine(QPointF(cb.left() + 2.8, cb.center().y() + 0.4), QPointF(cb.left() + 5.2, cb.bottom() - 3.0))
            painter.drawLine(QPointF(cb.left() + 5.2, cb.bottom() - 3.0), QPointF(cb.right() - 2.6, cb.top() + 3.0))
        else:
            painter.setBrush(Qt.BrushStyle.NoBrush)
            painter.setPen(QPen(QColor(muted_hex), 1.15))
            painter.drawRoundedRect(cb, 2.8, 2.8)

        star_x = int(cb.right()) + 5
        for i in range(1, 6):
            painter.drawPixmap(star_x, row1_y + 1, self._star_on if i <= it.ann.rating else self._star_off)
            star_x += 11

        badge_rect = QRectF(rect.right() - 35, row1_y - 1, 29, 15)
        if it.is_video:
            badge_bg = QColor("#4f46e5")
            badge_bg.setAlpha(120)
        elif it.is_raw:
            badge_bg = QColor("#f59e0b")
            badge_bg.setAlpha(110)
        else:
            badge_bg = QColor("#6b7280")
            badge_bg.setAlpha(65 if not is_light else 45)
        painter.setBrush(badge_bg)
        painter.setPen(Qt.PenStyle.NoPen)
        painter.drawRoundedRect(badge_rect, 3.5, 3.5)
        painter.setPen(QColor(fg_hex))
        painter.setFont(QFont("Segoe UI", 7, QFont.Weight.Bold))
        painter.drawText(badge_rect, Qt.AlignmentFlag.AlignCenter, it.ext[:4])

        # Рядок 2 під фото: назва файлу
        name_rect = QRect(rect.left() + 6, rect.bottom() - 20, rect.width() - 12, 16)
        f = QFont("Segoe UI", 8)
        painter.setFont(f)
        painter.setPen(QColor(fg_hex))
        fm = QFontMetrics(f)
        elided = fm.elidedText(it.name, Qt.TextElideMode.ElideMiddle, name_rect.width())
        painter.drawText(name_rect, Qt.AlignmentFlag.AlignCenter, elided)

        # Нижня кольорова смуга мітки
        if lbl_hex:
            bar = QRectF(rect.left() + 12, rect.bottom() - 3.5, rect.width() - 24, 2.5)
            painter.setBrush(QColor(lbl_hex))
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(bar, 1.2, 1.2)

        # Рамка вибору / фокусу
        if is_selected:
            bw = 2.6 if is_focused else 1.8
            bc = QColor(accent_hex)
            if not is_focused:
                bc.setAlpha(165)
            painter.setBrush(Qt.BrushStyle.NoBrush)
            painter.setPen(QPen(bc, bw))
            painter.drawRoundedRect(QRectF(rect).adjusted(bw / 2, bw / 2, -bw / 2, -bw / 2), 8.0, 8.0)

        painter.restore()


class PhotoGridWidget(QListWidget):
    emptySpaceClicked = Signal()
    tagToggleClicked = Signal(str)

    def __init__(self, delegate: PhotoCardDelegate, parent=None):
        super().__init__(parent)
        self._card_delegate = delegate
        self.setItemDelegate(delegate)
        self.setViewMode(QListWidget.ViewMode.IconMode)
        self.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.setMovement(QListWidget.Movement.Static)
        self.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        self.setSpacing(8)
        self.setDragEnabled(True)
        self.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.setUniformItemSizes(True)

    def mousePressEvent(self, event) -> None:
        pos = event.position().toPoint()
        item = self.itemAt(pos)
        if item is None and event.button() == Qt.MouseButton.LeftButton:
            self.clearSelection()
            self.setCurrentItem(None)
            self.emptySpaceClicked.emit()
            event.accept()
            return
        if item is not None and event.button() == Qt.MouseButton.LeftButton:
            vr = self.visualItemRect(item)
            if self._card_delegate.checkbox_rect(vr.adjusted(2, 2, -2, -2)).contains(pos):
                p = item.data(Qt.ItemDataRole.UserRole)
                if p:
                    self.tagToggleClicked.emit(p)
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
# Дерево папок із підтримкою Drag & Drop
# ---------------------------------------------------------------------------

class FolderTreeWidget(QTreeWidget):
    filesDroppedOnFolder = Signal(list, str, bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setHeaderHidden(True)
        self.setAcceptDrops(True)
        self.setDropIndicatorShown(True)
        self.setIndentation(14)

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


class DriveRowWidget(QWidget):
    def __init__(self, icon_name: str, name: str, badge: str, subtitle: str, color_hex: str, fg_hex: str, muted_hex: str):
        super().__init__()
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        bg_c = QColor(color_hex)
        bg_c.setAlpha(28)
        bd_c = QColor(color_hex)
        bd_c.setAlpha(85)
        self.setStyleSheet(
            f"DriveRowWidget {{ background: rgba({bg_c.red()},{bg_c.green()},{bg_c.blue()},28); "
            f"border: 1px solid rgba({bd_c.red()},{bd_c.green()},{bd_c.blue()},85); border-radius: 7px; }}"
        )
        lay = QHBoxLayout(self)
        lay.setContentsMargins(6, 4, 6, 4)
        lay.setSpacing(6)

        ico = QLabel()
        ico.setPixmap(make_icon(icon_name, color_hex, 16).pixmap(16, 16))
        ico.setStyleSheet("background: transparent; border: none;")
        lay.addWidget(ico)

        col = QVBoxLayout()
        col.setSpacing(0)
        top = QHBoxLayout()
        top.setSpacing(5)
        lbl_name = QLabel(name)
        lbl_name.setStyleSheet(f"color: {fg_hex}; font-weight: 600; font-size: 12px; background: transparent; border: none;")
        top.addWidget(lbl_name)
        lbl_badge = QLabel(badge)
        lbl_badge.setStyleSheet(
            f"color: {color_hex}; background: rgba({bg_c.red()},{bg_c.green()},{bg_c.blue()},60); "
            f"border-radius: 3px; padding: 0px 4px; font-size: 9px; font-weight: 700; border: none;"
        )
        top.addWidget(lbl_badge)
        top.addStretch(1)
        col.addLayout(top)
        if subtitle:
            lbl_sub = QLabel(subtitle)
            lbl_sub.setStyleSheet(f"color: {muted_hex}; font-size: 10px; background: transparent; border: none;")
            col.addWidget(lbl_sub)
        lay.addLayout(col, 1)


# ---------------------------------------------------------------------------
# Діалоги (Конфлікти, Метадані IPTC, Імпорт з карти, Експорт, Сертифікат)
# ---------------------------------------------------------------------------

class ConflictDialog(QDialog):
    def __init__(self, filename: str, dest_name: str, suggested: str, remaining: int, parent=None):
        super().__init__(parent)
        self.setWindowTitle(tr("Файл уже існує", "File Already Exists"))
        self.choice = "cancel"
        self.new_name = suggested
        self.apply_all = False

        layout = QVBoxLayout(self)
        msg = tr(
            f"У папці «{dest_name}» вже є файл «{filename}».",
            f"Folder “{dest_name}” already contains “{filename}”.",
        )
        if remaining > 0:
            msg += tr(f" (ще конфліктів: {remaining})", f" ({remaining} more conflicts)")
        layout.addWidget(QLabel(msg))

        self.name_edit = QLineEdit(suggested)
        layout.addWidget(QLabel(tr("Нове ім'я (для «Перейменувати»):", "New name (for Rename):")))
        layout.addWidget(self.name_edit)

        self.all_cb = QCheckBox(tr(f"Застосувати до всіх конфліктів ({remaining + 1})", f"Apply to all conflicts ({remaining + 1})"))
        if remaining == 0:
            self.all_cb.setVisible(False)
        layout.addWidget(self.all_cb)

        btns = QHBoxLayout()
        for label, key in [
            (tr("Замінити", "Replace"), "replace"),
            (tr("Копіювати дубль", "Keep Both"), "duplicate"),
            (tr("Перейменувати", "Rename"), "rename"),
            (tr("Пропустити", "Skip"), "skip"),
            (tr("Скасувати", "Cancel"), "cancel"),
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


class MetadataDialog(QDialog):
    def __init__(self, targets: List[MediaItem], parent=None):
        super().__init__(parent)
        self.targets = targets
        title = (
            tr(f"Метадані IPTC — {targets[0].name}", f"IPTC Metadata — {targets[0].name}")
            if len(targets) == 1
            else tr(f"Метадані IPTC ({len(targets)} файлів)", f"IPTC Metadata ({len(targets)} files)")
        )
        self.setWindowTitle(title)
        self.resize(440, 310)
        first = targets[0].ann

        lay = QFormLayout(self)
        self.caption_edit = QTextEdit()
        self.caption_edit.setFixedHeight(76)
        self.caption_edit.setPlainText(first.caption if len(targets) == 1 else "")
        lay.addRow(tr("Підпис:", "Caption:"), self.caption_edit)

        self.keywords_edit = QLineEdit(", ".join(first.keywords) if len(targets) == 1 else "")
        self.keywords_edit.setPlaceholderText(tr("через кому, напр.: весілля, портрет, сад", "comma-separated, e.g.: wedding, portrait, garden"))
        lay.addRow(tr("Ключові слова:", "Keywords:"), self.keywords_edit)

        self.creator_edit = QLineEdit(first.creator if len(targets) == 1 else "")
        lay.addRow(tr("Автор:", "Creator:"), self.creator_edit)

        self.copyright_edit = QLineEdit(first.copyright if len(targets) == 1 else "")
        lay.addRow(tr("Копірайт:", "Copyright:"), self.copyright_edit)

        note = QLabel(tr("Зберігається у XMP-файлі поруч із фото (оригінал не змінюється).", "Saved in an XMP sidecar next to the photo (original is untouched)."))
        note.setWordWrap(True)
        lay.addRow(note)

        btns = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        btns.button(QDialogButtonBox.StandardButton.Save).setText(tr("Зберегти", "Save"))
        btns.button(QDialogButtonBox.StandardButton.Cancel).setText(tr("Скасувати", "Cancel"))
        btns.accepted.connect(self.accept)
        btns.rejected.connect(self.reject)
        lay.addRow(btns)

    def apply_to_targets(self) -> None:
        caption = self.caption_edit.toPlainText().strip()
        kws = [k.strip() for k in self.keywords_edit.text().split(",") if k.strip()]
        creator = self.creator_edit.text().strip()
        copyright_txt = self.copyright_edit.text().strip()
        multi = len(self.targets) > 1
        for it in self.targets:
            if not multi or caption:
                it.ann.caption = caption
            if not multi or kws:
                it.ann.keywords = kws
            if not multi or creator:
                it.ann.creator = creator
            if not multi or copyright_txt:
                it.ann.copyright = copyright_txt
            write_xmp(it.path, it.ann)


class IngestDialog(QDialog):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle(tr("Імпорт з карти пам'яті", "Import from Memory Card"))
        self.resize(500, 260)
        lay = QFormLayout(self)

        src_row = QHBoxLayout()
        self.src_edit = QLineEdit(self._detect_sd_card())
        b_src = QPushButton(tr("Обрати…", "Browse…"))
        b_src.clicked.connect(lambda: self._pick_dir(self.src_edit))
        src_row.addWidget(self.src_edit, 1)
        src_row.addWidget(b_src)
        lay.addRow(tr("Джерело (карта/папка):", "Source (card/folder):"), src_row)

        dst_row = QHBoxLayout()
        self.dst_edit = QLineEdit(str(Path.home() / "Pictures"))
        b_dst = QPushButton(tr("Обрати…", "Browse…"))
        b_dst.clicked.connect(lambda: self._pick_dir(self.dst_edit))
        dst_row.addWidget(self.dst_edit, 1)
        dst_row.addWidget(b_dst)
        lay.addRow(tr("Основна папка:", "Primary folder:"), dst_row)

        bak_row = QHBoxLayout()
        self.bak_edit = QLineEdit("")
        self.bak_edit.setPlaceholderText(tr("Необов'язково", "Optional"))
        b_bak = QPushButton(tr("Обрати…", "Browse…"))
        b_bak.clicked.connect(lambda: self._pick_dir(self.bak_edit))
        bak_row.addWidget(self.bak_edit, 1)
        bak_row.addWidget(b_bak)
        lay.addRow(tr("Резервна копія:", "Backup folder:"), bak_row)

        self.by_date_cb = QCheckBox(tr("Створювати підпапку з датою (РРРР-ММ-ДД)", "Create date subfolder (YYYY-MM-DD)"))
        self.by_date_cb.setChecked(True)
        lay.addRow(self.by_date_cb)

        self.skip_dup_cb = QCheckBox(tr("Пропускати файли, які вже існують у папці призначення", "Skip files that already exist in destination"))
        self.skip_dup_cb.setChecked(True)
        lay.addRow(self.skip_dup_cb)

        btns = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        btns.button(QDialogButtonBox.StandardButton.Ok).setText(tr("Імпортувати", "Import"))
        btns.button(QDialogButtonBox.StandardButton.Cancel).setText(tr("Скасувати", "Cancel"))
        btns.accepted.connect(self.accept)
        btns.rejected.connect(self.reject)
        lay.addRow(btns)

    def _detect_sd_card(self) -> str:
        if os.name == "nt":
            for letter in string.ascii_uppercase:
                dcim = Path(f"{letter}:\\DCIM")
                if dcim.is_dir():
                    return str(dcim)
        return ""

    def _pick_dir(self, target: QLineEdit) -> None:
        d = QFileDialog.getExistingDirectory(self, tr("Виберіть папку", "Select folder"), target.text())
        if d:
            target.setText(d)


class ExportDialog(QDialog):
    def __init__(self, count: int, parent=None):
        super().__init__(parent)
        self.setWindowTitle(tr(f"Експорт фото ({count})", f"Export Photos ({count})"))
        self.resize(400, 220)
        layout = QFormLayout(self)

        self.fmt_combo = QComboBox()
        self.fmt_combo.addItems(["JPEG", "PNG", "TIFF", "WEBP"])
        layout.addRow(tr("Формат:", "Format:"), self.fmt_combo)

        self.size_combo = QComboBox()
        self.size_combo.addItems([tr("Оригінал", "Original"), "4000 px", "2560 px", "1920 px", "1280 px"])
        layout.addRow(tr("Розмір (довга сторона):", "Size (long edge):"), self.size_combo)

        self.quality_spin = QSpinBox()
        self.quality_spin.setRange(50, 100)
        self.quality_spin.setValue(90)
        self.quality_spin.setSuffix("%")
        layout.addRow(tr("Якість:", "Quality:"), self.quality_spin)

        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setText(tr("Обрати папку й експортувати…", "Choose Folder & Export…"))
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText(tr("Скасувати", "Cancel"))
        buttons.accepted.connect(self.accept)
        buttons.rejected.connect(self.reject)
        layout.addRow(buttons)

    def selected_max_px(self) -> Optional[int]:
        txt = self.size_combo.currentText()
        if self.size_combo.currentIndex() == 0:
            return None
        return int(txt.split()[0])


class CertificateDialog(QDialog):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle(tr("Сертифікат і про програму — PhotoSort", "Certificate & About — PhotoSort"))
        self.resize(500, 310)
        self.cer_path = find_local_cert_path()

        layout = QVBoxLayout(self)
        header = QLabel(f"PhotoSort v{APP_VERSION} • Windows {get_arch_label()}")
        font = header.font()
        font.setBold(True)
        font.setPointSize(12)
        header.setFont(font)
        layout.addWidget(header)

        author_lbl = QLabel(tr(f"Автор програми: {APP_AUTHOR_UK}  •  © 2026 {APP_AUTHOR_UK}", f"Author: {APP_AUTHOR_EN}  •  © 2026 {APP_AUTHOR_EN}"))
        author_font = author_lbl.font()
        author_font.setBold(True)
        author_lbl.setFont(author_font)
        layout.addWidget(author_lbl)

        raw_status = "rawpy (LibRaw)" if rawpy is not None else tr("вбудований pure-Python екстрактор JPEG-прев'ю", "built-in pure-Python JPEG preview extractor")
        heif_status = tr("увімкнено", "enabled") if "pillow_heif" in sys.modules else tr("недоступно", "unavailable")
        layout.addWidget(QLabel(tr(f"RAW-рушій: {raw_status}\nHEIC/HEIF: {heif_status}", f"RAW engine: {raw_status}\nHEIC/HEIF: {heif_status}")))

        self.status_lbl = QLabel("")
        self.status_lbl.setWordWrap(True)
        layout.addWidget(self.status_lbl)

        note = QLabel(
            tr(
                "Локальний сертифікат Authenticode додає довіру до PhotoSort.exe "
                "та майбутніх оновлень на цьому ПК після додавання до сховищ "
                "Root і TrustedPublisher.",
                "The local Authenticode certificate makes Windows trust PhotoSort.exe "
                "and future updates on this PC after installation into Root and "
                "TrustedPublisher stores.",
            )
        )
        note.setWordWrap(True)
        layout.addWidget(note)

        btns = QHBoxLayout()
        self.btn_install = QPushButton(tr("Встановити локальний сертифікат у Windows (UAC)", "Install Local Certificate in Windows (UAC)"))
        self.btn_install.clicked.connect(self._install_cert)
        btns.addWidget(self.btn_install)

        btn_folder = QPushButton(tr("Папка сертифіката", "Certificate Folder"))
        btn_folder.setEnabled(self.cer_path is not None)
        btn_folder.clicked.connect(self._open_cert_folder)
        btns.addWidget(btn_folder)
        layout.addLayout(btns)

        close_box = QDialogButtonBox(QDialogButtonBox.StandardButton.Close)
        close_box.button(QDialogButtonBox.StandardButton.Close).setText(tr("Закрити", "Close"))
        close_box.rejected.connect(self.reject)
        layout.addWidget(close_box)

        self._refresh_status()

    def _refresh_status(self) -> None:
        if self.cer_path is None:
            self.status_lbl.setText(tr("Локальний сертифікат: файл PhotoSort-LocalCert.cer не знайдено.", "Local certificate: PhotoSort-LocalCert.cer not found."))
            self.btn_install.setEnabled(False)
            return
        trusted = is_local_cert_trusted_windows()
        if trusted is True:
            state_txt = tr("Довірений у Windows (Root)", "Trusted in Windows (Root)")
        elif trusted is False:
            state_txt = tr("Ще не встановлено у довірені сховища Windows", "Not yet installed into Windows trusted stores")
        else:
            state_txt = tr("Доступний (перевірка довіри працює лише у Windows)", "Available (trust check works on Windows only)")
        self.status_lbl.setText(tr(f"Сертифікат: {self.cer_path.name}\nСтатус: {state_txt}\nШлях: {self.cer_path}", f"Certificate: {self.cer_path.name}\nStatus: {state_txt}\nPath: {self.cer_path}"))
        self.btn_install.setEnabled(os.name == "nt")

    def _install_cert(self) -> None:
        if os.name != "nt" or self.cer_path is None:
            return
        cer_str = str(self.cer_path)
        params = f'/c certutil -addstore -f Root "{cer_str}" && certutil -addstore -f TrustedPublisher "{cer_str}" && pause'
        try:
            rc = ctypes.windll.shell32.ShellExecuteW(None, "runas", "cmd.exe", params, None, 1)
            if rc <= 32:
                QMessageBox.warning(self, tr("Сертифікат", "Certificate"), tr(f"Не вдалося запустити встановлення (код {rc}).", f"Could not start installation (code {rc})."))
        except Exception as e:
            QMessageBox.warning(self, tr("Сертифікат", "Certificate"), tr(f"Помилка запуску UAC:\n{e}", f"UAC launch error:\n{e}"))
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
# Кастомізація гарячих клавіш (ShortcutsDialog)
# ---------------------------------------------------------------------------

UA_KEY_MIRROR = {
    "T": "Е", "Z": "Я", "F": "А", "S": "І", "H": "Р", "I": "Ш",
    "[": "Х", "]": "Ї", "A": "Ф", "B": "И", "C": "С", "D": "В",
    "E": "У", "G": "П", "J": "О", "K": "Л", "L": "Д", "M": "Ь",
    "N": "Т", "O": "Щ", "P": "З", "Q": "Й", "R": "К", "U": "Г",
    "V": "М", "W": "Ц", "X": "Ч", "Y": "Н",
}

# (action_id, category_id, uk_title, en_title, default_seq, disable_in_search)
SHORTCUT_DEFS: List[Tuple[str, str, str, str, str, bool]] = [
    ("prev_photo", "nav", "Попереднє фото", "Previous Photo", "Left", True),
    ("next_photo", "nav", "Наступне фото", "Next Photo", "Right", True),
    ("toggle_preview", "nav", "Відкрити / закрити перегляд", "Open / Close Preview", "Space", True),
    ("zoom_in", "view", "Збільшити", "Zoom In", "=", True),
    ("zoom_out", "view", "Зменшити", "Zoom Out", "-", True),
    ("zoom_toggle", "view", "Збільшити / Вмістити", "Zoom / Fit", "Z", True),
    ("zoom_reset", "view", "Скинути масштаб (Вмістити)", "Reset Zoom (Fit)", "Ctrl+0", False),
    ("toggle_info", "view", "Панель інформації", "Toggle Info Panel", "I", True),
    ("toggle_sidebar", "view", "Диски й папки", "Toggle Sidebar", "Ctrl+Alt+S", False),
    ("next_theme", "view", "Наступна тема", "Next Theme", "Alt+T", False),
    ("toggle_fullscreen", "fs", "Повний екран", "Toggle Fullscreen", "F", True),
    ("toggle_slideshow", "fs", "Слайдшоу (Старт / Пауза)", "Slideshow (Start / Pause)", "S", True),
    ("start_fs_slideshow", "fs", "Слайдшоу на весь екран", "Start Fullscreen Slideshow", "Shift+S", True),
    ("toggle_hud", "fs", "Показати / сховати панель (HUD)", "Toggle Fullscreen HUD", "H", True),
    ("toggle_tag", "cull", "Позначити / зняти позначку", "Tag / Untag", "T", True),
    ("select_tagged", "cull", "Вибрати всі позначені", "Select All Tagged", "Ctrl+Shift+T", False),
    ("clear_tags", "cull", "Зняти всі позначки", "Clear All Tags", "Ctrl+Alt+T", False),
    ("rotate_left", "cull", "Повернути ліворуч 90°", "Rotate Left 90°", "[", True),
    ("rotate_right", "cull", "Повернути праворуч 90°", "Rotate Right 90°", "]", True),
    ("auto_orient", "cull", "Автоповорот (аналіз)", "Auto-Orient (Analyze)", "Alt+R", False),
    ("open_folder", "files", "Відкрити папку…", "Open Folder…", "Ctrl+O", False),
    ("open_ingest", "files", "Імпорт з карти пам'яті…", "Import from Memory Card…", "Ctrl+Shift+I", False),
    ("open_export", "files", "Експорт / Конвертер…", "Export / Convert…", "Ctrl+Shift+E", False),
    ("open_metadata", "files", "Метадані IPTC…", "IPTC Metadata…", "Ctrl+Alt+M", False),
    ("open_shortcuts", "files", "Гарячі клавіші…", "Keyboard Shortcuts…", "Ctrl+,", False),
    ("copy_clip", "files", "Копіювати у буфер", "Copy to Clipboard", "Ctrl+C", True),
    ("select_all", "files", "Вибрати все", "Select All", "Ctrl+A", True),
    ("deselect_all", "files", "Зняти вибір", "Deselect All", "Ctrl+D", False),
    ("copy_tagged", "files", "Копіювати позначені в папку…", "Copy Tagged to Folder…", "Ctrl+Shift+C", False),
    ("move_tagged", "files", "Перемістити позначені в папку…", "Move Tagged to Folder…", "Ctrl+Shift+M", False),
    ("new_folder", "files", "Нова папка…", "New Folder…", "Ctrl+Shift+N", False),
    ("reload_folder", "files", "Оновити папку", "Reload Folder", "F5", False),
    ("reveal_explorer", "files", "Показати у Провіднику", "Show in Explorer", "Ctrl+Shift+R", False),
    ("move_trash", "files", "Перемістити у Кошик", "Move to Trash", "Delete", True),
    ("tab_grid", "tabs", "Вкладка: Сітка", "Tab: Grid", "Ctrl+1", False),
    ("tab_preview", "tabs", "Вкладка: Перегляд", "Tab: Preview", "Ctrl+2", False),
    ("tab_convert", "tabs", "Вкладка: Конвертер", "Tab: Convert", "Ctrl+3", False),
]

SHORTCUT_CAT_TITLES: List[Tuple[str, str, str]] = [
    ("nav", "Навігація", "Navigation"),
    ("view", "Перегляд і масштаб", "View & Zoom"),
    ("fs", "Повний екран і слайдшоу", "Fullscreen & Slideshow"),
    ("cull", "Відбір і поворот", "Culling & Rotation"),
    ("files", "Файли та інструменти", "Files & Tools"),
    ("tabs", "Вкладки", "Tabs"),
]


class ShortcutsDialog(QDialog):
    def __init__(self, current_map: Dict[str, str], on_apply, parent=None):
        super().__init__(parent)
        self.setWindowTitle(tr("Гарячі клавіші — PhotoSort", "Keyboard Shortcuts — PhotoSort"))
        self.resize(560, 620)
        self._defaults = {aid: seq for aid, _, _, _, seq, _ in SHORTCUT_DEFS}
        self._bindings = dict(self._defaults)
        for k, v in current_map.items():
            if k in self._bindings:
                self._bindings[k] = v
        self._on_apply = on_apply
        self._recording_id: Optional[str] = None
        self._buttons: Dict[str, QPushButton] = {}
        self._reset_btns: Dict[str, QToolButton] = {}
        self._rows: List[Tuple[str, str, QWidget]] = []

        root = QVBoxLayout(self)
        top = QHBoxLayout()
        lbl_h = QLabel(tr("Гарячі клавіші", "Keyboard Shortcuts"))
        f = lbl_h.font()
        f.setBold(True)
        f.setPointSize(13)
        lbl_h.setFont(f)
        top.addWidget(lbl_h)
        top.addStretch(1)
        self.search = QLineEdit()
        self.search.setPlaceholderText(tr("Пошук дії…", "Search action…"))
        self.search.setFixedWidth(180)
        self.search.textChanged.connect(self._filter_rows)
        top.addWidget(self.search)
        btn_all = QPushButton(tr("Скинути всі", "Reset All"))
        btn_all.clicked.connect(self._reset_all)
        top.addWidget(btn_all)
        root.addLayout(top)

        self.conflict_lbl = QLabel("")
        self.conflict_lbl.setWordWrap(True)
        self.conflict_lbl.setStyleSheet(
            "background: rgba(245,158,11,40); border: 1px solid rgba(245,158,11,120);"
            "border-radius: 6px; padding: 6px 10px; font-size: 11.5px;"
        )
        self.conflict_lbl.setVisible(False)
        root.addWidget(self.conflict_lbl)

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        body = QWidget()
        bl = QVBoxLayout(body)
        bl.setSpacing(6)
        bl.setAlignment(Qt.AlignmentFlag.AlignTop)

        for cat_id, uk_cat, en_cat in SHORTCUT_CAT_TITLES:
            hdr = QLabel(tr(uk_cat, en_cat).upper())
            hdr.setObjectName("SectionHeader")
            bl.addWidget(hdr)
            for aid, cid, uk_t, en_t, def_seq, _ in SHORTCUT_DEFS:
                if cid != cat_id:
                    continue
                row_w = QWidget()
                rl = QHBoxLayout(row_w)
                rl.setContentsMargins(6, 2, 6, 2)
                title_lbl = QLabel(tr(uk_t, en_t))
                rl.addWidget(title_lbl, 1)
                rb = QToolButton()
                rb.setText("↺")
                rb.setToolTip(tr("Скинути до стандартної клавіші", "Reset to default"))
                rb.setVisible(self._bindings[aid] != def_seq)
                rb.clicked.connect(lambda checked=False, a=aid: self._reset_one(a))
                self._reset_btns[aid] = rb
                rl.addWidget(rb)

                kb = QPushButton(self._bindings[aid] or "—")
                kb.setFixedWidth(124)
                kb.clicked.connect(lambda checked=False, a=aid: self._start_record(a))
                self._buttons[aid] = kb
                rl.addWidget(kb)
                bl.addWidget(row_w)
                self._rows.append((tr(uk_t, en_t).lower(), aid, row_w))

        scroll.setWidget(body)
        root.addWidget(scroll, 1)

        hint = QLabel(tr("Клікніть по клавіші й натисніть нову комбінацію (Esc — скасувати).", "Click a shortcut and press a new key combination (Esc to cancel)."))
        hint.setStyleSheet("font-size: 11px; color: #9aa0ab;")
        root.addWidget(hint)

        btns = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok)
        btns.button(QDialogButtonBox.StandardButton.Ok).setText(tr("Готово", "Done"))
        btns.accepted.connect(self._save_and_close)
        root.addWidget(btns)

    def _filter_rows(self, text: str) -> None:
        q = text.strip().lower()
        for label_l, aid, row_w in self._rows:
            seq_l = (self._bindings.get(aid) or "").lower()
            row_w.setVisible(not q or q in label_l or q in seq_l)

    def _start_record(self, aid: str) -> None:
        if self._recording_id and self._recording_id in self._buttons:
            prev = self._recording_id
            self._buttons[prev].setText(self._bindings[prev] or "—")
        self._recording_id = aid
        self._buttons[aid].setText(tr("Натисніть…", "Press key…"))
        self.grabKeyboard()

    def keyPressEvent(self, event: QKeyEvent) -> None:
        if not self._recording_id:
            super().keyPressEvent(event)
            return
        key = event.key()
        if key in (Qt.Key.Key_Control, Qt.Key.Key_Shift, Qt.Key.Key_Alt, Qt.Key.Key_Meta):
            return
        aid = self._recording_id
        self.releaseKeyboard()
        self._recording_id = None
        if key == Qt.Key.Key_Escape:
            self._buttons[aid].setText(self._bindings[aid] or "—")
            return
        mods = event.modifiers() & (
            Qt.KeyboardModifier.ControlModifier
            | Qt.KeyboardModifier.ShiftModifier
            | Qt.KeyboardModifier.AltModifier
            | Qt.KeyboardModifier.MetaModifier
        )
        seq = QKeySequence(int(mods.value) | int(key)).toString(QKeySequence.SequenceFormat.PortableText)
        if not seq:
            self._buttons[aid].setText(self._bindings[aid] or "—")
            return
        conflict_id = None
        for other_id, other_seq in list(self._bindings.items()):
            if other_id != aid and other_seq and other_seq.lower() == seq.lower():
                self._bindings[other_id] = ""
                self._buttons[other_id].setText("—")
                self._reset_btns[other_id].setVisible(True)
                conflict_id = other_id
        self._bindings[aid] = seq
        self._buttons[aid].setText(seq)
        self._reset_btns[aid].setVisible(seq != self._defaults[aid])
        if conflict_id:
            titles = {a: tr(u, e) for a, _, u, e, _, _ in SHORTCUT_DEFS}
            self.conflict_lbl.setText(
                tr(
                    f"«{seq}» перепризначено з «{titles.get(conflict_id, conflict_id)}» на «{titles.get(aid, aid)}».",
                    f"“{seq}” was reassigned from “{titles.get(conflict_id, conflict_id)}” to “{titles.get(aid, aid)}”.",
                )
            )
            self.conflict_lbl.setVisible(True)
        else:
            self.conflict_lbl.setVisible(False)
        event.accept()

    def _reset_one(self, aid: str) -> None:
        self._bindings[aid] = self._defaults[aid]
        self._buttons[aid].setText(self._defaults[aid] or "—")
        self._reset_btns[aid].setVisible(False)
        self.conflict_lbl.setVisible(False)

    def _reset_all(self) -> None:
        for aid, def_seq in self._defaults.items():
            self._bindings[aid] = def_seq
            self._buttons[aid].setText(def_seq or "—")
            self._reset_btns[aid].setVisible(False)
        self.conflict_lbl.setVisible(False)

    def _save_and_close(self) -> None:
        if self._recording_id:
            self.releaseKeyboard()
            self._recording_id = None
        custom_only = {k: v for k, v in self._bindings.items() if v != self._defaults[k]}
        self._on_apply(custom_only)
        self.accept()

    def reject(self) -> None:
        if self._recording_id:
            self.releaseKeyboard()
            self._recording_id = None
        super().reject()


# ---------------------------------------------------------------------------
# Головне вікно PhotoSort (1:1 з обома скріншотами macOS PhotoSort)
# ---------------------------------------------------------------------------

class PhotoSortWindow(QMainWindow):
    def __init__(self, initial_folder: Optional[Path] = None):
        super().__init__()
        self.setWindowTitle(f"PhotoSort {APP_VERSION} — Windows {get_arch_label()}")
        self.resize(1440, 900)

        self.settings = QSettings("PhotoSort", "PhotoSortWindows")
        global CURRENT_LANG
        saved_lang = self.settings.value("language", "")
        if saved_lang in ("uk", "en"):
            self.lang = saved_lang
        else:
            self.lang = "uk" if QLocale.system().name().lower().startswith("uk") else "en"
        CURRENT_LANG = self.lang

        saved_theme = self.settings.value("theme", "graphite")
        self.theme_key = saved_theme if saved_theme in THEMES else "graphite"

        self.current_folder: Optional[Path] = None
        self.items: List[MediaItem] = []
        self.visible: List[MediaItem] = []
        self.item_by_path: Dict[str, MediaItem] = {}
        self.row_by_path: Dict[str, int] = {}
        self.thumb_cache: OrderedDict[str, QPixmap] = OrderedDict()
        self._thumb_pending: set = set()
        self._folder_gen = 0
        self._last_color_dot_state = None
        self._pending_prefetch_row: Optional[int] = None

        self._thumb_scroll_timer = QTimer(self)
        self._thumb_scroll_timer.setSingleShot(True)
        self._thumb_scroll_timer.setInterval(40)
        self._thumb_scroll_timer.timeout.connect(self._queue_visible_thumbs)

        self._prefetch_timer = QTimer(self)
        self._prefetch_timer.setSingleShot(True)
        self._prefetch_timer.setInterval(90)
        self._prefetch_timer.timeout.connect(self._run_pending_prefetch)

        self.include_subfolders = False
        self.sort_key = "name"
        self.sort_asc = True
        self.media_filter = "all"     # all, photos, videos
        self.tag_filter = "all"       # all, tagged, untagged
        self.label_filter: Optional[str] = None
        self.min_rating = 0
        self.exact_rating: Optional[int] = None
        self.search_text = ""
        self.thumb_size = int(self.settings.value("thumbSize", 170))
        self.busy = False

        self.is_fullscreen = False
        self._saved_panels = (True, True)
        self._fullscreen_hud_visible = False
        self._hud_hovering = False
        self._hud_hide_timer = QTimer(self)
        self._hud_hide_timer.setSingleShot(True)
        self._hud_hide_timer.setInterval(2500)
        self._hud_hide_timer.timeout.connect(self._auto_hide_fullscreen_hud)
        self.slideshow_active = False
        self.slideshow_interval_sec = max(1, min(60, int(self.settings.value("slideshowInterval", 3))))
        saved_tr = str(self.settings.value("slideshowTransition", "fade"))
        self.slideshow_transition = saved_tr if saved_tr in ("fade", "slide", "none") else "fade"
        try:
            saved_td = float(self.settings.value("slideshowTransitionDuration", 0.65))
        except Exception:
            saved_td = 0.65
        self.slideshow_transition_duration = max(0.15, min(3.0, saved_td))
        loop_val = self.settings.value("slideshowLoop", True)
        self.slideshow_loop = loop_val if isinstance(loop_val, bool) else str(loop_val).lower() not in ("false", "0")
        self.slideshow_timer = QTimer(self)
        self.slideshow_timer.timeout.connect(self._slideshow_tick)

        self.custom_shortcuts: Dict[str, str] = {}
        raw_sc = self.settings.value("customShortcuts", "")
        if raw_sc:
            try:
                parsed = json.loads(str(raw_sc))
                if isinstance(parsed, dict):
                    self.custom_shortcuts = {str(k): str(v) for k, v in parsed.items()}
            except Exception:
                self.custom_shortcuts = {}
        self._shortcut_objs: List[QShortcut] = []
        self._text_shortcuts: List[QShortcut] = []

        self.preview_cache: OrderedDict[str, QPixmap] = OrderedDict()
        self._preview_req_id = 0
        self._preview_pending: set = set()

        self.preview_pool = QThreadPool(self)
        self.preview_pool.setMaxThreadCount(2)
        self.thumb_pool = QThreadPool(self)
        self.thumb_pool.setMaxThreadCount(max(1, min(2, (os.cpu_count() or 2) // 2)))
        self.io_pool = QThreadPool(self)
        self.io_pool.setMaxThreadCount(2)
        self.thumb_signals = ThumbSignals()
        self.thumb_signals.loaded.connect(self._on_thumb_loaded)
        self.preview_signals = PreviewSignals()
        self.preview_signals.loaded.connect(self._on_preview_loaded)
        self.transfer_signals = TransferSignals()
        self.transfer_signals.progress.connect(self._on_op_progress)
        self.transfer_signals.finished.connect(self._on_op_finished)

        self._build_ui()
        self._apply_theme(self.theme_key)
        self._retranslate_ui()
        self._update_folder_header()
        self._update_status_bar()

        if initial_folder and initial_folder.is_dir():
            self.open_folder(initial_folder)
        else:
            last = self.settings.value("lastFolder", "")
            if last and os.path.isdir(last):
                self.open_folder(Path(last))

    def _fg_hex(self) -> str:
        return THEMES[self.theme_key][4]

    def _muted_hex(self) -> str:
        return THEMES[self.theme_key][5]

    def _accent_hex(self) -> str:
        return THEMES[self.theme_key][6]

    def _filter_active(self) -> bool:
        return (
            self.media_filter != "all"
            or self.tag_filter != "all"
            or self.label_filter is not None
            or self.min_rating > 0
            or self.exact_rating is not None
        )

    def _rating_only_active(self) -> bool:
        return self.min_rating > 0 or self.exact_rating is not None

    def _tagged_items(self) -> List[MediaItem]:
        return [x for x in self.items if x.ann.tagged]

    def _rated_items(self, exact: Optional[int] = None) -> List[MediaItem]:
        if exact is None:
            return [x for x in self.items if x.ann.rating > 0]
        return [x for x in self.items if x.ann.rating == exact]

    def _make_tb_btn(self, tooltip: str, checkable: bool = False) -> QToolButton:
        b = QToolButton()
        b.setObjectName("TbBtn")
        b.setToolTip(tooltip)
        b.setCheckable(checkable)
        b.setAutoRaise(False)
        b.setIconSize(QSize(16, 16))
        b.setFixedSize(QSize(30, 28))
        return b

    def _make_hud_btn(self, tooltip: str, icon_name: str) -> QToolButton:
        b = QToolButton()
        b.setObjectName("HudBtn")
        b.setToolTip(tooltip)
        b.setIcon(make_icon(icon_name, "#f2f3f5", 16))
        b.setIconSize(QSize(16, 16))
        b.setFixedSize(QSize(26, 26))
        return b

    def _build_ui(self) -> None:
        central = QWidget()
        root = QVBoxLayout(central)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(0)
        self.setCentralWidget(central)

        # ------------------------------------------------------------------
        # 1. ВЕРХНЯ ПАНЕЛЬ (точно як на скріншотах macOS PhotoSort)
        # ------------------------------------------------------------------
        self.toolbar_frame = QFrame()
        self.toolbar_frame.setObjectName("TopBar")
        self.toolbar_frame.setFixedHeight(48)
        tb = QHBoxLayout(self.toolbar_frame)
        tb.setContentsMargins(10, 6, 10, 6)
        tb.setSpacing(4)

        # Ліва група: сайдбар, відкрити, імпорт SD + назва папки
        self.btn_sidebar = self._make_tb_btn("Диски й папки", checkable=True)
        self.btn_sidebar.setChecked(True)
        self.btn_sidebar.clicked.connect(self._toggle_sidebar)
        tb.addWidget(self.btn_sidebar)

        self.btn_open = self._make_tb_btn("Відкрити папку (Ctrl+O)")
        self.btn_open.clicked.connect(self.choose_folder)
        tb.addWidget(self.btn_open)

        self.btn_ingest = self._make_tb_btn("Імпорт з карти пам'яті (Ctrl+Shift+I)")
        self.btn_ingest.clicked.connect(self.open_ingest_dialog)
        tb.addWidget(self.btn_ingest)

        tb.addSpacing(6)
        title_box = QVBoxLayout()
        title_box.setSpacing(0)
        title_box.setContentsMargins(0, 0, 0, 0)
        self.lbl_folder_title = QLabel("PhotoSort")
        self.lbl_folder_title.setObjectName("FolderTitle")
        self.lbl_folder_path = QLabel("")
        self.lbl_folder_path.setObjectName("FolderSubtitle")
        title_box.addWidget(self.lbl_folder_title)
        title_box.addWidget(self.lbl_folder_path)
        tb.addLayout(title_box)

        tb.addStretch(1)

        # Центральний сегментований перемикач режимів: Сітка / Перегляд / Конвертація
        self.mode_seg = QFrame()
        self.mode_seg.setObjectName("ModeSegment")
        seg_l = QHBoxLayout(self.mode_seg)
        seg_l.setContentsMargins(2, 2, 2, 2)
        seg_l.setSpacing(2)
        self.mode_group = QButtonGroup(self)
        self.mode_group.setExclusive(True)

        self.btn_mode_grid = QToolButton()
        self.btn_mode_grid.setObjectName("SegBtn")
        self.btn_mode_grid.setCheckable(True)
        self.btn_mode_grid.setChecked(True)
        self.btn_mode_grid.setToolTip("Сітка")
        self.btn_mode_grid.setFixedSize(36, 24)
        self.btn_mode_grid.clicked.connect(lambda: self.set_tab(0))

        self.btn_mode_preview = QToolButton()
        self.btn_mode_preview.setObjectName("SegBtn")
        self.btn_mode_preview.setCheckable(True)
        self.btn_mode_preview.setToolTip("Перегляд (Space / Enter)")
        self.btn_mode_preview.setFixedSize(36, 24)
        self.btn_mode_preview.clicked.connect(lambda: self.set_tab(1))

        self.btn_mode_convert = QToolButton()
        self.btn_mode_convert.setObjectName("SegBtn")
        self.btn_mode_convert.setCheckable(True)
        self.btn_mode_convert.setToolTip("Конвертація / Експорт")
        self.btn_mode_convert.setFixedSize(36, 24)
        self.btn_mode_convert.clicked.connect(lambda: self.set_tab(2))

        for i, b in enumerate((self.btn_mode_grid, self.btn_mode_preview, self.btn_mode_convert)):
            self.mode_group.addButton(b, i)
            seg_l.addWidget(b)
        tb.addWidget(self.mode_seg)

        tb.addStretch(1)

        # Права група кнопок
        self.btn_subfolders = self._make_tb_btn("Включати підпапки", checkable=True)
        self.btn_subfolders.clicked.connect(self._toggle_subfolders)
        tb.addWidget(self.btn_subfolders)

        self.btn_sort = self._make_tb_btn("Сортування")
        self.btn_sort.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_sort)

        self.btn_star_filter = self._make_tb_btn("Тільки фото з зірочками (за рейтингом)", checkable=True)
        self.btn_star_filter.clicked.connect(self.toggle_star_filter)
        tb.addWidget(self.btn_star_filter)

        self.btn_filter = self._make_tb_btn("Фільтр")
        self.btn_filter.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_filter)

        tb.addSpacing(4)
        self.lbl_thumb_sm = QLabel()
        self.lbl_thumb_sm.setFixedSize(12, 12)
        tb.addWidget(self.lbl_thumb_sm)

        self.size_slider = QSlider(Qt.Orientation.Horizontal)
        self.size_slider.setRange(100, 360)
        self.size_slider.setValue(self.thumb_size)
        self.size_slider.setFixedWidth(86)
        self.size_slider.valueChanged.connect(self._on_thumb_size_changed)
        tb.addWidget(self.size_slider)

        self.lbl_thumb_lg = QLabel()
        self.lbl_thumb_lg.setFixedSize(16, 16)
        tb.addWidget(self.lbl_thumb_lg)
        tb.addSpacing(4)

        self.btn_fullscreen = self._make_tb_btn(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.btn_fullscreen.clicked.connect(self.toggle_fullscreen)
        tb.addWidget(self.btn_fullscreen)

        self.btn_slideshow = self._make_tb_btn(tr("Слайдшоу (S)", "Slideshow (S)"))
        self.btn_slideshow.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_slideshow)

        self.btn_rotate = self._make_tb_btn(tr("Поворот і автоповорот", "Rotate & Auto-Orient"))
        self.btn_rotate.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_rotate)

        self.btn_more = self._make_tb_btn(tr("Дії", "Actions"))
        self.btn_more.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_more)

        self.btn_shortcuts = self._make_tb_btn(tr("Гарячі клавіші (Ctrl+,)", "Keyboard Shortcuts (Ctrl+,)"))
        self.btn_shortcuts.clicked.connect(self.open_shortcuts_dialog)
        tb.addWidget(self.btn_shortcuts)

        self.btn_theme = self._make_tb_btn(tr("Вибір теми оформлення", "Choose theme"))
        self.btn_theme.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_theme)

        self.btn_lang = self._make_tb_btn(tr("Мова / Language", "Language"))
        self.btn_lang.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_lang)

        self.btn_share = self._make_tb_btn(tr("Поділитися / Надіслати", "Share"))
        self.btn_share.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        tb.addWidget(self.btn_share)

        self.btn_info = self._make_tb_btn(tr("Панель інформації (I)", "Inspector (I)"), checkable=True)
        self.btn_info.setChecked(True)
        self.btn_info.clicked.connect(self._toggle_info)
        tb.addWidget(self.btn_info)

        tb.addSpacing(4)
        self.search_edit = QLineEdit()
        self.search_edit.setObjectName("SearchBox")
        self.search_edit.setPlaceholderText(tr("Ім'я, ключові слова, камера", "Name, keywords, camera"))
        self.search_edit.setClearButtonEnabled(True)
        self.search_edit.setFixedWidth(155)
        self.search_edit.textChanged.connect(self._on_search)
        self.search_edit.installEventFilter(self)
        tb.addWidget(self.search_edit)

        root.addWidget(self.toolbar_frame)

        # ------------------------------------------------------------------
        # 2. ОСНОВНИЙ РОБОЧИЙ ПРОСТІР (Сайдбар | Центр | Інспектор)
        # ------------------------------------------------------------------
        self.splitter = QSplitter(Qt.Orientation.Horizontal)
        self.splitter.setHandleWidth(1)
        root.addWidget(self.splitter, 1)

        # 2A. Лівий сайдбар
        self.sidebar_panel = QFrame()
        self.sidebar_panel.setObjectName("SidebarPanel")
        self.sidebar_panel.setMinimumWidth(220)
        self.sidebar_panel.setMaximumWidth(360)
        sb_l = QVBoxLayout(self.sidebar_panel)
        sb_l.setContentsMargins(0, 0, 0, 0)
        sb_l.setSpacing(0)

        self.tree = FolderTreeWidget()
        self.tree.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.tree.itemClicked.connect(self._on_tree_clicked)
        self.tree.itemExpanded.connect(self._on_tree_expanded)
        self.tree.filesDroppedOnFolder.connect(self._on_files_dropped)
        self.tree.customContextMenuRequested.connect(self._show_folder_context_menu)
        sb_l.addWidget(self.tree, 1)

        self.sidebar_footer = QFrame()
        self.sidebar_footer.setObjectName("SidebarFooter")
        sf_l = QHBoxLayout(self.sidebar_footer)
        sf_l.setContentsMargins(10, 6, 8, 6)
        self.btn_sb_open = QPushButton("Відкрити…")
        self.btn_sb_open.setObjectName("FlatBtn")
        self.btn_sb_open.clicked.connect(self.choose_folder)
        sf_l.addWidget(self.btn_sb_open)
        sf_l.addStretch(1)
        self.btn_sb_refresh = QToolButton()
        self.btn_sb_refresh.setObjectName("FlatIconBtn")
        self.btn_sb_refresh.setToolTip("Оновити диски")
        self.btn_sb_refresh.setFixedSize(24, 24)
        self.btn_sb_refresh.clicked.connect(self._populate_sidebar)
        sf_l.addWidget(self.btn_sb_refresh)
        sb_l.addWidget(self.sidebar_footer)
        self.splitter.addWidget(self.sidebar_panel)

        # 2B. Центр: стек Сітка / Перегляд / Конвертація
        self.stack = QStackedWidget()
        self.splitter.addWidget(self.stack)

        # Сторінка 0: Сітка
        self.card_delegate = PhotoCardDelegate(self)
        self.grid = PhotoGridWidget(self.card_delegate)
        self.grid.itemSelectionChanged.connect(self._on_selection_changed)
        self.grid.itemDoubleClicked.connect(lambda _: self.set_tab(1))
        self.grid.emptySpaceClicked.connect(self._on_selection_changed)
        self.grid.tagToggleClicked.connect(self._toggle_tag_by_path)
        self.grid.customContextMenuRequested.connect(self._show_grid_context_menu)
        self.grid.verticalScrollBar().valueChanged.connect(lambda _: self._thumb_scroll_timer.start())
        self.stack.addWidget(self.grid)

        # Сторінка 1: Повноекранний перегляд із плаваючою панеллю HUD (як на скріншоті 2)
        self.preview_page = QWidget()
        self.preview_page.setObjectName("PreviewPage")
        pv_grid = QGridLayout(self.preview_page)
        pv_grid.setContentsMargins(0, 0, 0, 0)
        pv_grid.setSpacing(0)

        self.zoom_view = SmoothZoomView()
        self.zoom_view.setMouseTracking(True)
        self.zoom_view.viewport().setMouseTracking(True)
        self.zoom_view.viewport().installEventFilter(self)
        self.zoom_view.zoomChanged.connect(self._on_zoom_changed)
        self.zoom_view.swipeRequested.connect(self._step_preview)
        self.zoom_view.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.zoom_view.customContextMenuRequested.connect(self._show_preview_context_menu)
        pv_grid.addWidget(self.zoom_view, 0, 0)

        # Верхній лівий індикатор слайдшоу
        self.pv_slideshow_badge = QLabel("")
        self.pv_slideshow_badge.setStyleSheet(
            "background: rgba(20,22,26,210); color: #ffffff; border: 1px solid rgba(255,255,255,40);"
            "border-radius: 12px; padding: 4px 10px; font-size: 11px; font-weight: 700;"
        )
        self.pv_slideshow_badge.setVisible(False)
        ss_badge_wrap = QHBoxLayout()
        ss_badge_wrap.setContentsMargins(14, 14, 0, 0)
        ss_badge_wrap.addWidget(self.pv_slideshow_badge)
        ss_badge_wrap.addStretch(1)
        pv_grid.addLayout(ss_badge_wrap, 0, 0, Qt.AlignmentFlag.AlignTop | Qt.AlignmentFlag.AlignLeft)

        # Верхній правий вихід із повного екрана + хрестик закриття перегляду
        self.btn_pv_fs_exit = QPushButton(tr("Вийти з повного екрана (Esc)", "Exit Fullscreen (Esc)"), self.preview_page)
        self.btn_pv_fs_exit.setStyleSheet(
            "QPushButton { background: rgba(18,20,24,205); color: #ffffff; border: 1px solid rgba(255,255,255,62);"
            "border-radius: 14px; padding: 5px 12px; font-size: 11.5px; font-weight: 700; }"
            "QPushButton:hover { background: rgba(61,140,245,220); border-color: #ffffff; }"
        )
        self.btn_pv_fs_exit.setVisible(False)
        self.btn_pv_fs_exit.clicked.connect(self.exit_fullscreen)
        self.btn_pv_fs_exit.installEventFilter(self)

        self.btn_pv_fs = QToolButton(self.preview_page)
        self.btn_pv_fs.setObjectName("PvCloseBtn")
        self.btn_pv_fs.setIcon(make_icon("fullscreen", "#141414", 14))
        self.btn_pv_fs.setFixedSize(28, 28)
        self.btn_pv_fs.setToolTip(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.btn_pv_fs.clicked.connect(self.toggle_fullscreen)

        self.btn_pv_close = QToolButton(self.preview_page)
        self.btn_pv_close.setObjectName("PvCloseBtn")
        self.btn_pv_close.setIcon(make_icon("close_x", "#141414", 14))
        self.btn_pv_close.setFixedSize(28, 28)
        self.btn_pv_close.setToolTip(tr("Закрити перегляд (Esc)", "Close preview (Esc)"))
        self.btn_pv_close.clicked.connect(lambda: self.exit_fullscreen() if self.is_fullscreen else self.set_tab(0))
        self.btn_pv_close.installEventFilter(self)
        close_wrap = QHBoxLayout()
        close_wrap.setContentsMargins(0, 14, 14, 0)
        close_wrap.setSpacing(8)
        close_wrap.addStretch(1)
        close_wrap.addWidget(self.btn_pv_fs_exit)
        close_wrap.addWidget(self.btn_pv_fs)
        close_wrap.addWidget(self.btn_pv_close)
        pv_grid.addLayout(close_wrap, 0, 0, Qt.AlignmentFlag.AlignTop | Qt.AlignmentFlag.AlignRight)

        # Плаваюча панель HUD внизу перегляду
        self.preview_hud = QFrame(self.preview_page)
        self.preview_hud.setObjectName("PreviewHUD")
        self.preview_hud.installEventFilter(self)
        hud_outer = QVBoxLayout(self.preview_hud)
        hud_outer.setContentsMargins(10, 7, 10, 7)
        hud_outer.setSpacing(4)

        hud_row1 = QHBoxLayout()
        hud_row1.setSpacing(5)

        self.hud_tag_btn = self._make_hud_btn("Позначити / зняти (T)", "check_off")
        self.hud_tag_btn.clicked.connect(self.toggle_tag_selected)
        hud_row1.addWidget(self.hud_tag_btn)

        self.hud_stars: List[QToolButton] = []
        for r in range(1, 6):
            sb_btn = QToolButton()
            sb_btn.setObjectName("HudBtn")
            sb_btn.setFixedSize(18, 22)
            sb_btn.setIcon(QIcon(make_star_pixmap(False, 14, "#9ca3af")))
            sb_btn.clicked.connect(lambda checked=False, rating=r: self.set_rating_selected(rating))
            self.hud_stars.append(sb_btn)
            hud_row1.addWidget(sb_btn)

        self.hud_label_btns: Dict[str, QPushButton] = {}
        for key, title, hex_color in COLOR_LABELS:
            if key == "none" or not hex_color:
                continue
            cb = QPushButton()
            cb.setObjectName("ColorDot")
            cb.setFixedSize(16, 16)
            cb.setToolTip(title)
            cb.setProperty("hex", hex_color)
            cb.clicked.connect(lambda checked=False, k=key: self.set_label_selected(k))
            self.hud_label_btns[key] = cb
            hud_row1.addWidget(cb)

        hud_row1.addSpacing(4)
        self.hud_name = QLabel("")
        self.hud_name.setStyleSheet("color: #ffffff; font-weight: 700; font-size: 13px; background: transparent;")
        hud_row1.addWidget(self.hud_name)

        self.hud_index = QLabel("")
        self.hud_index.setStyleSheet("color: rgba(255,255,255,168); font-size: 12px; background: transparent;")
        hud_row1.addWidget(self.hud_index)

        hud_row1.addWidget(self._hud_sep())
        self.btn_hrl = self._make_hud_btn(tr("Повернути ліворуч 90° ([)", "Rotate left 90° ([)"), "rotate_left")
        self.btn_hrl.clicked.connect(lambda: self.rotate_selected(-90))
        self.btn_hrr = self._make_hud_btn(tr("Повернути праворуч 90° (])", "Rotate right 90° (])"), "rotate_right")
        self.btn_hrr.clicked.connect(lambda: self.rotate_selected(90))
        self.btn_hau = self._make_hud_btn(tr("Автоповорот (Alt+R)", "Auto-orient (Alt+R)"), "wand")
        self.btn_hau.clicked.connect(self.auto_orient_selected)
        hud_row1.addWidget(self.btn_hrl)
        hud_row1.addWidget(self.btn_hrr)
        hud_row1.addWidget(self.btn_hau)

        hud_row1.addWidget(self._hud_sep())
        self.btn_zo = self._make_hud_btn(tr("Зменшити (-)", "Zoom out (-)"), "zoom_out")
        self.btn_zo.clicked.connect(lambda: self.zoom_view.set_zoom(self.zoom_view._zoom / 1.35))
        self.hud_zoom_btn = QPushButton(tr("Вмістити", "Fit"))
        self.hud_zoom_btn.setObjectName("HudPill")
        self.hud_zoom_btn.clicked.connect(self.toggle_zoom_preview)
        self.btn_zi = self._make_hud_btn(tr("Збільшити (+)", "Zoom in (+)"), "zoom_in")
        self.btn_zi.clicked.connect(lambda: self.zoom_view.set_zoom(self.zoom_view._zoom * 1.35))
        hud_row1.addWidget(self.btn_zo)
        hud_row1.addWidget(self.hud_zoom_btn)
        hud_row1.addWidget(self.btn_zi)

        hud_row1.addWidget(self._hud_sep())
        self.hud_ss_btn = self._make_hud_btn(tr("Слайдшоу (S)", "Slideshow (S)"), "play")
        self.hud_ss_btn.clicked.connect(self.toggle_slideshow)
        self.hud_ss_int_btn = QToolButton()
        self.hud_ss_int_btn.setObjectName("HudPillBtn")
        self.hud_ss_int_btn.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.hud_ss_int_btn.setText(f"{self.slideshow_interval_sec}{tr('с', 's')}")
        self.hud_ss_int_btn.setToolTip(tr("Інтервал слайдшоу", "Slideshow interval"))
        self.hud_fs_btn = self._make_hud_btn(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"), "fullscreen")
        self.hud_fs_btn.clicked.connect(self.toggle_fullscreen)
        hud_row1.addWidget(self.hud_ss_btn)
        hud_row1.addWidget(self.hud_ss_int_btn)
        hud_row1.addWidget(self.hud_fs_btn)

        hud_row1.addWidget(self._hud_sep())
        self.btn_hcp = self._make_hud_btn(tr("Копіювати у буфер (Ctrl+C)", "Copy to clipboard (Ctrl+C)"), "copy")
        self.btn_hcp.clicked.connect(self.copy_selected_to_clipboard)
        self.btn_hcf = self._make_hud_btn(tr("Копіювати в папку…", "Copy to folder…"), "folder_plus")
        self.btn_hcf.clicked.connect(lambda: self.transfer_dialog(move=False))
        self.btn_hmf = self._make_hud_btn(tr("Перемістити в папку…", "Move to folder…"), "folder")
        self.btn_hmf.clicked.connect(lambda: self.transfer_dialog(move=True))
        self.btn_hex = self._make_hud_btn(tr("Експортувати фото…", "Export photo…"), "export_down")
        self.btn_hex.clicked.connect(self.open_export_dialog)
        self.btn_hsh = self._make_hud_btn(tr("Поділитися / Відкрити…", "Share…"), "share_up")
        self.btn_hsh.clicked.connect(self._share_selected_quick)
        self.btn_htr = self._make_hud_btn(tr("У Кошик (Delete)", "Move to Trash (Delete)"), "trash")
        self.btn_htr.clicked.connect(self.trash_selected)
        for bw in (self.btn_hcp, self.btn_hcf, self.btn_hmf, self.btn_hex, self.btn_hsh, self.btn_htr):
            hud_row1.addWidget(bw)

        hud_outer.addLayout(hud_row1)

        self.hud_exif = QLabel("")
        self.hud_exif.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.hud_exif.setStyleSheet("color: rgba(255,255,255,185); font-size: 11px; background: transparent;")
        hud_outer.addWidget(self.hud_exif)

        hud_wrap = QHBoxLayout()
        hud_wrap.setContentsMargins(16, 0, 16, 16)
        hud_wrap.addStretch(1)
        hud_wrap.addWidget(self.preview_hud)
        hud_wrap.addStretch(1)
        pv_grid.addLayout(hud_wrap, 0, 0, Qt.AlignmentFlag.AlignBottom)
        self.pv_slideshow_badge.raise_()
        self.btn_pv_fs_exit.raise_()
        self.btn_pv_fs.raise_()
        self.btn_pv_close.raise_()
        self.preview_hud.raise_()
        self.stack.addWidget(self.preview_page)

        # Сторінка 2: Вбудована конвертація / експорт
        self.convert_page = self._build_convert_page()
        self.stack.addWidget(self.convert_page)

        # 2C. Права панель інформації (точно як на скріншотах)
        self.info_scroll = QScrollArea()
        self.info_scroll.setObjectName("InfoPanel")
        self.info_scroll.setWidgetResizable(True)
        self.info_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.info_scroll.setMinimumWidth(305)
        self.info_scroll.setMaximumWidth(390)
        info_box = QWidget()
        info_box.setObjectName("InfoBox")
        il = QVBoxLayout(info_box)
        il.setContentsMargins(10, 10, 10, 10)
        il.setSpacing(10)
        il.setAlignment(Qt.AlignmentFlag.AlignTop)

        self.info_title = QLabel("Немає вибраного файлу")
        self.info_title.setObjectName("InfoTitle")
        self.info_title.setWordWrap(True)
        il.addWidget(self.info_title)

        # Картка позначки / рейтингу / міток / фільтра рейтингу
        self.rate_card = QFrame()
        self.rate_card.setObjectName("InfoCard")
        rc_l = QVBoxLayout(self.rate_card)
        rc_l.setContentsMargins(10, 10, 10, 10)
        rc_l.setSpacing(8)

        self.chk_tag = QCheckBox("Позначено")
        self.chk_tag.clicked.connect(self.toggle_tag_selected)
        rc_l.addWidget(self.chk_tag)

        self.lbl_eval = QLabel("Оцінити фото")
        self.lbl_eval.setObjectName("MutedSmall")
        rc_l.addWidget(self.lbl_eval)

        stars_row = QHBoxLayout()
        stars_row.setSpacing(4)
        self.star_btns: List[QToolButton] = []
        for r in range(1, 6):
            sb_btn = QToolButton()
            sb_btn.setObjectName("StarBtn")
            sb_btn.setFixedSize(26, 26)
            sb_btn.setIconSize(QSize(18, 18))
            sb_btn.setIcon(QIcon(make_star_pixmap(False, 18, "#6c7380")))
            sb_btn.clicked.connect(lambda checked=False, rating=r: self.set_rating_selected(rating))
            self.star_btns.append(sb_btn)
            stars_row.addWidget(sb_btn)
        stars_row.addStretch(1)
        rc_l.addLayout(stars_row)

        color_row = QHBoxLayout()
        color_row.setSpacing(7)
        self.info_label_btns: Dict[str, QPushButton] = {}
        for key, title, hex_color in COLOR_LABELS:
            if key == "none" or not hex_color:
                continue
            cb = QPushButton()
            cb.setObjectName("ColorDot")
            cb.setFixedSize(18, 18)
            cb.setToolTip(title)
            cb.setProperty("hex", hex_color)
            cb.clicked.connect(lambda checked=False, k=key: self.set_label_selected(k))
            self.info_label_btns[key] = cb
            color_row.addWidget(cb)
        self.lbl_color_name = QLabel("")
        self.lbl_color_name.setObjectName("MutedSmall")
        color_row.addWidget(self.lbl_color_name)
        color_row.addStretch(1)
        rc_l.addLayout(color_row)

        div_r = QFrame()
        div_r.setFrameShape(QFrame.Shape.HLine)
        div_r.setObjectName("Hairline")
        rc_l.addWidget(div_r)

        rf_head = QHBoxLayout()
        self.lbl_rf = QLabel("ПОКАЗАТИ ЗА РЕЙТИНГОМ")
        self.lbl_rf.setObjectName("SectionHeader")
        rf_head.addWidget(self.lbl_rf)
        rf_head.addStretch(1)
        self.btn_rf_all = QPushButton("Усі")
        self.btn_rf_all.setObjectName("LinkBtn")
        self.btn_rf_all.setVisible(False)
        self.btn_rf_all.clicked.connect(self.reset_filters)
        rf_head.addWidget(self.btn_rf_all)
        rc_l.addLayout(rf_head)

        rf_row = QHBoxLayout()
        rf_row.setSpacing(4)
        self.rf_btns: Dict[Optional[int], QPushButton] = {}
        btn_any = QPushButton("★+")
        btn_any.setObjectName("PillBtn")
        btn_any.clicked.connect(lambda: self.show_only_rating(None))
        self.rf_btns[None] = btn_any
        rf_row.addWidget(btn_any)
        for r in range(1, 6):
            pb = QPushButton(f"{r}★")
            pb.setObjectName("PillBtn")
            pb.clicked.connect(lambda checked=False, rating=r: self.show_only_rating(rating))
            self.rf_btns[r] = pb
            rf_row.addWidget(pb)
        rf_row.addStretch(1)
        rc_l.addLayout(rf_row)
        il.addWidget(self.rate_card)

        # ПОВОРОТ
        self.lbl_rot_sec = self._section_label("ПОВОРОТ")
        il.addWidget(self.lbl_rot_sec)
        rot_row = QHBoxLayout()
        rot_row.setSpacing(6)
        self.btn_info_rot_l = QPushButton()
        self.btn_info_rot_l.setObjectName("SoftBtn")
        self.btn_info_rot_l.setToolTip("Повернути ліворуч 90° ([)")
        self.btn_info_rot_l.setFixedWidth(36)
        self.btn_info_rot_l.clicked.connect(lambda: self.rotate_selected(-90))
        self.btn_info_rot_r = QPushButton()
        self.btn_info_rot_r.setObjectName("SoftBtn")
        self.btn_info_rot_r.setToolTip("Повернути праворуч 90° (])")
        self.btn_info_rot_r.setFixedWidth(36)
        self.btn_info_rot_r.clicked.connect(lambda: self.rotate_selected(90))
        self.btn_info_auto_rot = QPushButton(" Автоповорот")
        self.btn_info_auto_rot.setObjectName("SoftBtn")
        self.btn_info_auto_rot.clicked.connect(self.auto_orient_selected)
        self.btn_info_rot_0 = QPushButton("0°")
        self.btn_info_rot_0.setObjectName("SoftBtn")
        self.btn_info_rot_0.setFixedWidth(36)
        self.btn_info_rot_0.setVisible(False)
        self.btn_info_rot_0.clicked.connect(self.reset_rotation_selected)
        rot_row.addWidget(self.btn_info_rot_l)
        rot_row.addWidget(self.btn_info_rot_r)
        rot_row.addWidget(self.btn_info_auto_rot)
        rot_row.addWidget(self.btn_info_rot_0)
        rot_row.addStretch(1)
        il.addLayout(rot_row)

        # ШВИДКЕ НАДСИЛАННЯ
        self.lbl_share_sec = self._section_label("ШВИДКЕ НАДСИЛАННЯ")
        il.addWidget(self.lbl_share_sec)
        self.btn_quick_share = QPushButton(" Поділитися / Копіювати…")
        self.btn_quick_share.setObjectName("SoftBtn")
        self.btn_quick_share.clicked.connect(self._share_selected_quick)
        il.addWidget(self.btn_quick_share)

        # ФАЙЛ
        self.lbl_file_sec = self._section_label("ФАЙЛ")
        il.addWidget(self.lbl_file_sec)
        self.file_grid = QGridLayout()
        self.file_grid.setContentsMargins(0, 0, 0, 0)
        self.file_grid.setHorizontalSpacing(10)
        self.file_grid.setVerticalSpacing(3)
        self.file_grid.setColumnStretch(1, 1)
        il.addLayout(self.file_grid)

        # ЗЙОМКА (EXIF)
        self.lbl_exif_sec = self._section_label("ЗЙОМКА")
        il.addWidget(self.lbl_exif_sec)
        self.exif_grid = QGridLayout()
        self.exif_grid.setContentsMargins(0, 0, 0, 0)
        self.exif_grid.setHorizontalSpacing(10)
        self.exif_grid.setVerticalSpacing(3)
        self.exif_grid.setColumnStretch(1, 1)
        il.addLayout(self.exif_grid)

        # ОПИС (IPTC)
        self.lbl_iptc_sec = self._section_label("ОПИС (IPTC)")
        il.addWidget(self.lbl_iptc_sec)
        self.iptc_grid = QGridLayout()
        self.iptc_grid.setContentsMargins(0, 0, 0, 0)
        self.iptc_grid.setHorizontalSpacing(10)
        self.iptc_grid.setVerticalSpacing(3)
        self.iptc_grid.setColumnStretch(1, 1)
        il.addLayout(self.iptc_grid)

        self.btn_edit_iptc = QPushButton("Редагувати…")
        self.btn_edit_iptc.setObjectName("SoftBtn")
        self.btn_edit_iptc.setSizePolicy(QSizePolicy.Policy.Fixed, QSizePolicy.Policy.Fixed)
        self.btn_edit_iptc.clicked.connect(self.open_metadata_dialog)
        il.addWidget(self.btn_edit_iptc)

        # Останній ряд із 3 кнопок (точно як на скріншотах: Експорт… | Редактор ▾ | Провідник)
        bottom_btns = QHBoxLayout()
        bottom_btns.setSpacing(4)
        self.btn_inf_export = QPushButton("Експорт…")
        self.btn_inf_export.setObjectName("SoftBtn")
        self.btn_inf_export.clicked.connect(self.open_export_dialog)

        self.btn_inf_editor = QToolButton()
        self.btn_inf_editor.setObjectName("SoftBtn")
        self.btn_inf_editor.setText("Редактор")
        self.btn_inf_editor.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.btn_inf_editor.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextOnly)
        self._build_editor_menu()

        self.btn_inf_explorer = QPushButton("Провідник")
        self.btn_inf_explorer.setObjectName("SoftBtn")
        self.btn_inf_explorer.clicked.connect(self.reveal_in_explorer)

        bottom_btns.addWidget(self.btn_inf_export)
        bottom_btns.addWidget(self.btn_inf_editor)
        bottom_btns.addWidget(self.btn_inf_explorer)
        bottom_btns.addStretch(1)
        il.addLayout(bottom_btns)
        il.addStretch(1)

        self.info_scroll.setWidget(info_box)
        self.splitter.addWidget(self.info_scroll)
        self.splitter.setSizes([230, 895, 315])

        # ------------------------------------------------------------------
        # 3. НИЖНІЙ СТАТУС-БАР (точно як на скріншотах: 3 дії + прогрес %)
        # ------------------------------------------------------------------
        self.status_bar_frame = QFrame()
        self.status_bar_frame.setObjectName("StatusBarFrame")
        self.status_bar_frame.setFixedHeight(36)
        sbl = QHBoxLayout(self.status_bar_frame)
        sbl.setContentsMargins(12, 4, 12, 4)
        sbl.setSpacing(8)

        self.lbl_files_count = QLabel("Файлів: 0")
        self.lbl_files_count.setObjectName("StatusText")
        self.lbl_sel_count = QLabel("Вибрано: 0")
        self.lbl_sel_count.setObjectName("StatusText")
        sbl.addWidget(self.lbl_files_count)
        sbl.addWidget(self.lbl_sel_count)

        self.status_sep = QFrame()
        self.status_sep.setFrameShape(QFrame.Shape.VLine)
        self.status_sep.setObjectName("Hairline")
        self.status_sep.setFixedHeight(16)
        sbl.addWidget(self.status_sep)

        self.btn_sb_select_tagged = QPushButton("Вибрати позначені (0)")
        self.btn_sb_select_tagged.setObjectName("PrimaryPill")
        self.btn_sb_select_tagged.clicked.connect(self.select_tagged)
        sbl.addWidget(self.btn_sb_select_tagged)

        self.btn_sb_copy = QPushButton("Копіювати в…")
        self.btn_sb_copy.setObjectName("StatusBtn")
        self.btn_sb_copy.clicked.connect(lambda: self.transfer_dialog(move=False, tagged_only=True))
        sbl.addWidget(self.btn_sb_copy)

        self.btn_sb_move = QPushButton("Перемістити в…")
        self.btn_sb_move.setObjectName("StatusBtn")
        self.btn_sb_move.clicked.connect(lambda: self.transfer_dialog(move=True, tagged_only=True))
        sbl.addWidget(self.btn_sb_move)

        self.btn_sb_newfolder = QPushButton("Нова папка…")
        self.btn_sb_newfolder.setObjectName("StatusBtn")
        self.btn_sb_newfolder.clicked.connect(lambda: self.new_folder_from_selection(tagged_only=True))
        sbl.addWidget(self.btn_sb_newfolder)

        sbl.addStretch(1)
        self.status_msg = QLabel("")
        self.status_msg.setObjectName("StatusText")
        sbl.addWidget(self.status_msg)

        self.progress_bar = QProgressBar()
        self.progress_bar.setFixedSize(150, 10)
        self.progress_bar.setTextVisible(False)
        self.progress_bar.setVisible(False)
        self.progress_pct = QLabel("")
        self.progress_pct.setObjectName("StatusText")
        self.progress_pct.setVisible(False)
        sbl.addWidget(self.progress_bar)
        sbl.addWidget(self.progress_pct)
        root.addWidget(self.status_bar_frame)

        # Гарячі клавіші (налаштовувані + українська розкладка)
        self._rebuild_shortcuts()

    def _shortcut_handlers(self) -> Dict[str, object]:
        return {
            "prev_photo": lambda: self.stack.currentIndex() == 1 and self._step_preview(-1),
            "next_photo": lambda: self.stack.currentIndex() == 1 and self._step_preview(1),
            "toggle_preview": self._on_space,
            "zoom_in": lambda: self.zoom_view.animate_zoom_to(self.zoom_view._target_zoom * 1.35) if self.stack.currentIndex() == 1 else self.size_slider.setValue(min(360, self.size_slider.value() + 24)),
            "zoom_out": lambda: self.zoom_view.animate_zoom_to(self.zoom_view._target_zoom / 1.35) if self.stack.currentIndex() == 1 else self.size_slider.setValue(max(100, self.size_slider.value() - 24)),
            "zoom_toggle": self.toggle_zoom_preview,
            "zoom_reset": lambda: self.stack.currentIndex() == 1 and self.zoom_view.animate_zoom_to(1.0),
            "toggle_info": self._toggle_info,
            "toggle_sidebar": self._toggle_sidebar,
            "next_theme": self._next_theme,
            "toggle_fullscreen": self.toggle_fullscreen,
            "toggle_slideshow": self.toggle_slideshow,
            "start_fs_slideshow": lambda: self.start_slideshow(enter_fullscreen=True),
            "toggle_hud": self._toggle_fullscreen_hud,
            "toggle_tag": self.toggle_tag_selected,
            "select_tagged": self.select_tagged,
            "clear_tags": self.clear_all_tags,
            "rotate_left": lambda: self.rotate_selected(-90),
            "rotate_right": lambda: self.rotate_selected(90),
            "auto_orient": self.auto_orient_selected,
            "open_folder": self.choose_folder,
            "open_ingest": self.open_ingest_dialog,
            "open_export": self.open_export_dialog,
            "open_metadata": self.open_metadata_dialog,
            "open_shortcuts": self.open_shortcuts_dialog,
            "copy_clip": self.copy_selected_to_clipboard,
            "select_all": lambda: self.grid.selectAll(),
            "deselect_all": self._clear_selection,
            "copy_tagged": lambda: self.transfer_dialog(move=False, tagged_only=True),
            "move_tagged": lambda: self.transfer_dialog(move=True, tagged_only=True),
            "new_folder": lambda: self.new_folder_from_selection(tagged_only=False),
            "reload_folder": lambda: self.current_folder and self.open_folder(self.current_folder),
            "reveal_explorer": self.reveal_in_explorer,
            "move_trash": self.trash_selected,
            "tab_grid": lambda: self.set_tab(0),
            "tab_preview": lambda: self.set_tab(1),
            "tab_convert": lambda: self.set_tab(2),
        }

    def _rebuild_shortcuts(self) -> None:
        for sc in self._shortcut_objs:
            sc.setEnabled(False)
            sc.deleteLater()
        self._shortcut_objs.clear()
        self._text_shortcuts.clear()

        handlers = self._shortcut_handlers()
        def _bind(seq: str, fn, disable_in_search: bool = False):
            if not seq:
                return
            sc = QShortcut(QKeySequence(seq), self, fn)
            self._shortcut_objs.append(sc)
            if disable_in_search:
                self._text_shortcuts.append(sc)

        for aid, _, _, _, def_seq, dis_search in SHORTCUT_DEFS:
            fn = handlers.get(aid)
            if fn is None:
                continue
            seq = self.custom_shortcuts.get(aid, def_seq)
            if not seq:
                continue
            _bind(seq, fn, dis_search)
            if len(seq) == 1 and seq.upper() in UA_KEY_MIRROR:
                _bind(UA_KEY_MIRROR[seq.upper()], fn, dis_search)

        # Постійні системні клавіші
        _bind("F11", self.toggle_fullscreen, False)
        _bind("Escape", self._on_escape, False)
        _bind("Return", self.toggle_preview, True)
        _bind("+", lambda: self.zoom_view.animate_zoom_to(self.zoom_view._target_zoom * 1.35) if self.stack.currentIndex() == 1 else self.size_slider.setValue(min(360, self.size_slider.value() + 24)), True)
        for r in range(0, 6):
            _bind(str(r), lambda rating=r: self.set_rating_selected(rating), True)
        for skey, lkey in [("6", "red"), ("7", "yellow"), ("8", "green"), ("9", "blue")]:
            _bind(skey, lambda k=lkey: self.set_label_selected(k), True)

    def _next_theme(self) -> None:
        keys = list(THEMES.keys())
        idx = keys.index(self.theme_key) if self.theme_key in keys else 0
        nxt = keys[(idx + 1) % len(keys)]
        self._apply_theme(nxt)
        self.status_msg.setText(tr(f"Тема: {theme_title(nxt)}", f"Theme: {theme_title(nxt)}"))

    def open_shortcuts_dialog(self) -> None:
        def _apply(new_custom: Dict[str, str]) -> None:
            self.custom_shortcuts = dict(new_custom)
            self.settings.setValue("customShortcuts", json.dumps(self.custom_shortcuts))
            self._rebuild_shortcuts()
        dlg = ShortcutsDialog(self.custom_shortcuts, _apply, self)
        dlg.exec()

    def eventFilter(self, obj, event):
        if obj is self.search_edit:
            if event.type() == QEvent.Type.FocusIn:
                for sc in self._text_shortcuts:
                    sc.setEnabled(False)
            elif event.type() == QEvent.Type.FocusOut:
                for sc in self._text_shortcuts:
                    sc.setEnabled(True)
        elif obj in (self.preview_hud, self.btn_pv_fs_exit, self.btn_pv_close):
            if event.type() == QEvent.Type.Enter:
                self._hud_hovering = True
                self._hud_hide_timer.stop()
            elif event.type() == QEvent.Type.Leave:
                self._hud_hovering = False
                if self.is_fullscreen and self._fullscreen_hud_visible:
                    self._hud_hide_timer.start()
        elif obj is self.zoom_view.viewport() and self.is_fullscreen and event.type() == QEvent.Type.MouseMove:
            y = event.position().y()
            vh = self.zoom_view.viewport().height()
            if y <= 78 or y >= vh - 96:
                if not self._fullscreen_hud_visible:
                    self._set_fullscreen_hud_visible(True)
                if not self._hud_hovering:
                    self._hud_hide_timer.start()
        return super().eventFilter(obj, event)

    def changeEvent(self, event) -> None:
        super().changeEvent(event)
        if event.type() == QEvent.Type.WindowStateChange:
            now_full = bool(self.windowState() & Qt.WindowState.WindowFullScreen)
            if self.is_fullscreen and not now_full:
                self.exit_fullscreen()

    def _hud_sep(self) -> QFrame:
        f = QFrame()
        f.setFrameShape(QFrame.Shape.VLine)
        f.setFixedHeight(16)
        f.setStyleSheet("color: rgba(255,255,255,58); background: rgba(255,255,255,58); max-width: 1px;")
        return f

    def _section_label(self, text: str) -> QLabel:
        lbl = QLabel(text)
        lbl.setObjectName("SectionHeader")
        return lbl

    def _build_convert_page(self) -> QWidget:
        page = QWidget()
        outer = QVBoxLayout(page)
        outer.setAlignment(Qt.AlignmentFlag.AlignCenter)
        card = QFrame()
        card.setObjectName("InfoCard")
        card.setFixedWidth(480)
        lay = QFormLayout(card)
        lay.setContentsMargins(20, 18, 20, 18)
        lay.setSpacing(10)

        self.conv_head = QLabel(tr("Конвертація та експорт фото", "Convert & Export Photos"))
        self.conv_head.setStyleSheet("font-size: 16px; font-weight: 700;")
        lay.addRow(self.conv_head)

        self.conv_src_lbl = QLabel(tr("Джерело:", "Source:"))
        self.conv_src_combo = QComboBox()
        self.conv_src_combo.addItems([tr("Вибрані фото", "Selected photos"), tr("Позначені фото", "Tagged photos"), tr("Усі видимі фото", "All visible photos")])
        lay.addRow(self.conv_src_lbl, self.conv_src_combo)

        self.conv_fmt_lbl = QLabel(tr("Формат:", "Format:"))
        self.conv_fmt_combo = QComboBox()
        self.conv_fmt_combo.addItems(["JPEG", "PNG", "TIFF", "WEBP"])
        lay.addRow(self.conv_fmt_lbl, self.conv_fmt_combo)

        self.conv_size_lbl = QLabel(tr("Розмір (довга сторона):", "Size (long edge):"))
        self.conv_size_combo = QComboBox()
        self.conv_size_combo.addItems([tr("Оригінал", "Original"), "4000 px", "2560 px", "1920 px", "1280 px"])
        lay.addRow(self.conv_size_lbl, self.conv_size_combo)

        self.conv_quality_lbl = QLabel(tr("Якість:", "Quality:"))
        self.conv_quality_spin = QSpinBox()
        self.conv_quality_spin.setRange(50, 100)
        self.conv_quality_spin.setValue(90)
        self.conv_quality_spin.setSuffix("%")
        lay.addRow(self.conv_quality_lbl, self.conv_quality_spin)

        self.conv_go_btn = QPushButton(tr("Обрати папку й експортувати…", "Choose Folder & Export…"))
        self.conv_go_btn.setObjectName("PrimaryPill")
        self.conv_go_btn.clicked.connect(self._run_embedded_export)
        lay.addRow(self.conv_go_btn)

        outer.addWidget(card)
        return page

    def _build_slideshow_menu(self) -> QMenu:
        m = QMenu(self)
        m.addAction(
            tr("Зупинити слайдшоу (S)", "Stop Slideshow (S)") if self.slideshow_active else tr("Запустити слайдшоу (S)", "Start Slideshow (S)"),
            self.toggle_slideshow,
        )
        m.addAction(tr("Слайдшоу на весь екран", "Start Fullscreen Slideshow"), lambda: self.start_slideshow(enter_fullscreen=True))
        m.addSeparator()
        for sec in (2, 3, 5, 8, 10):
            act = m.addAction(f"{sec} {tr('с', 's')}", lambda s=sec: self._set_slideshow_interval(s))
            act.setCheckable(True)
            act.setChecked(self.slideshow_interval_sec == sec)
        m.addSeparator()
        a_loop = m.addAction(tr("Повторювати по колу", "Loop Slideshow"), self._toggle_slideshow_loop)
        a_loop.setCheckable(True)
        a_loop.setChecked(self.slideshow_loop)
        m.addSeparator()
        m_tr = m.addMenu(tr("Перехід", "Transition"))
        for key, uk_lbl, en_lbl in (("fade", "Плавне згасання", "Smooth Crossfade"), ("slide", "Плавний зсув", "Smooth Slide"), ("none", "Без ефекту", "None")):
            at = m_tr.addAction(tr(uk_lbl, en_lbl), lambda k=key: self._set_slideshow_transition(k))
            at.setCheckable(True)
            at.setChecked(self.slideshow_transition == key)
        m_td = m.addMenu(tr("Час переходу", "Transition Duration"))
        for dur in (0.2, 0.4, 0.65, 1.0, 1.5, 2.0, 3.0):
            lbl = f"{dur:g} {tr('с', 's')}"
            ad = m_td.addAction(lbl, lambda d=dur: self._set_slideshow_transition_duration(d))
            ad.setCheckable(True)
            ad.setChecked(abs(self.slideshow_transition_duration - dur) < 0.05)
        return m

    def _build_toolbar_menus(self) -> None:
        # Сортування
        m_sort = QMenu(self)
        for key, _ in SORT_KEYS:
            act = m_sort.addAction(sort_title(key), lambda k=key: self._set_sort(k))
            act.setCheckable(True)
            act.setChecked(self.sort_key == key)
        m_sort.addSeparator()
        a_asc = m_sort.addAction(tr("За зростанням", "Ascending"), lambda: self._set_sort_dir(True))
        a_asc.setCheckable(True)
        a_asc.setChecked(self.sort_asc)
        a_desc = m_sort.addAction(tr("За спаданням", "Descending"), lambda: self._set_sort_dir(False))
        a_desc.setCheckable(True)
        a_desc.setChecked(not self.sort_asc)
        self.btn_sort.setMenu(m_sort)

        # Фільтр
        m_flt = QMenu(self)
        for mk, mt in [("all", tr("Фото й відео", "Photos & Videos")), ("photos", tr("Тільки фото", "Photos Only")), ("videos", tr("Тільки відео", "Videos Only"))]:
            a = m_flt.addAction(mt, lambda v=mk: self._set_media_filter(v))
            a.setCheckable(True)
            a.setChecked(self.media_filter == mk)
        m_flt.addSeparator()
        for tk, tt in [("all", tr("Усі", "All")), ("tagged", tr("Тільки позначені", "Tagged Only")), ("untagged", tr("Тільки непозначені", "Untagged Only"))]:
            a = m_flt.addAction(tt, lambda v=tk: self._set_tag_filter(v))
            a.setCheckable(True)
            a.setChecked(self.tag_filter == tk)
        m_flt.addSeparator()
        for r in range(0, 6):
            txt = tr("Будь-який рейтинг", "Any Rating") if r == 0 else ("★" * r + (tr(" і вище", "+") if r < 5 else ""))
            a = m_flt.addAction(txt, lambda rv=r: self._set_min_rating(rv))
            a.setCheckable(True)
            a.setChecked(self.min_rating == r and self.exact_rating is None)
        m_flt.addSeparator()
        for lk, _, _ in COLOR_LABELS:
            a = m_flt.addAction(tr("Будь-яка мітка", "Any Label") if lk == "none" else label_title(lk), lambda lv=lk: self._set_label_filter(None if lv == "none" else lv))
            a.setCheckable(True)
            a.setChecked((self.label_filter is None and lk == "none") or self.label_filter == lk)
        m_flt.addSeparator()
        m_flt.addAction(tr("Скинути фільтри", "Reset Filters"), self.reset_filters)
        self.btn_filter.setMenu(m_flt)

        # Слайдшоу
        ss_menu = self._build_slideshow_menu()
        self.btn_slideshow.setMenu(ss_menu)
        self.hud_ss_int_btn.setMenu(self._build_slideshow_menu())

        # Поворот
        m_rot = QMenu(self)
        m_rot.addAction(tr("Повернути ліворуч 90° ([)", "Rotate Left 90° ([)"), lambda: self.rotate_selected(-90))
        m_rot.addAction(tr("Повернути праворуч 90° (])", "Rotate Right 90° (])"), lambda: self.rotate_selected(90))
        m_rot.addAction(tr("Повернути на 180°", "Rotate 180°"), lambda: self.rotate_selected(180))
        m_rot.addAction(tr("Скинути поворот (0°)", "Reset Rotation (0°)"), self.reset_rotation_selected)
        m_rot.addSeparator()
        m_rot.addAction(tr("Автоповорот вибраних (Alt+R)", "Auto-Orient Selected (Alt+R)"), self.auto_orient_selected)
        m_rot.addAction(tr("Автоповорот усієї папки", "Auto-Orient Whole Folder"), self.auto_orient_folder)
        self.btn_rotate.setMenu(m_rot)

        # Дії (⋯)
        m_more = QMenu(self)
        m_more.addAction(tr("Вибрати всі позначені", "Select All Tagged"), self.select_tagged)
        m_more.addAction(tr("Копіювати позначені в папку…", "Copy Tagged to Folder…"), lambda: self.transfer_dialog(move=False, tagged_only=True))
        m_more.addAction(tr("Перемістити позначені в папку…", "Move Tagged to Folder…"), lambda: self.transfer_dialog(move=True, tagged_only=True))
        m_more.addAction(tr("Нова папка з позначених…", "New Folder from Tagged…"), lambda: self.new_folder_from_selection(tagged_only=True))
        m_more.addSeparator()
        m_more.addAction(tr("Копіювати у буфер (Ctrl+C)", "Copy to Clipboard (Ctrl+C)"), self.copy_selected_to_clipboard)
        m_more.addAction(tr("Копіювати вибрані в папку…", "Copy Selected to Folder…"), lambda: self.transfer_dialog(move=False, tagged_only=False))
        m_more.addAction(tr("Перемістити вибрані в папку…", "Move Selected to Folder…"), lambda: self.transfer_dialog(move=True, tagged_only=False))
        m_more.addAction(tr("Нова папка з вибраних…", "New Folder from Selected…"), lambda: self.new_folder_from_selection(tagged_only=False))
        m_more.addSeparator()
        m_more.addAction(tr("Експорт фото… (Ctrl+Shift+E)", "Export Photos… (Ctrl+Shift+E)"), self.open_export_dialog)
        m_more.addAction(tr("Метадані IPTC…", "IPTC Metadata…"), self.open_metadata_dialog)
        m_more.addAction(tr("Гарячі клавіші… (Ctrl+,)", "Keyboard Shortcuts… (Ctrl+,)"), self.open_shortcuts_dialog)
        m_more.addSeparator()
        m_more.addAction(tr("Вибрати всі (Ctrl+A)", "Select All (Ctrl+A)"), lambda: self.grid.selectAll())
        m_more.addAction(tr("Інвертувати вибір", "Invert Selection"), self.invert_selection)
        m_more.addAction(tr("Зняти всі позначки", "Clear All Tags"), self.clear_all_tags)
        m_more.addSeparator()
        m_more.addAction(tr("Сертифікат і про програму…", "Certificate & About…"), self.open_certificate_dialog)
        self.btn_more.setMenu(m_more)

        # Тема оформлення
        m_theme = QMenu(self)
        for key, vals in THEMES.items():
            card_hex = vals[2]
            act = m_theme.addAction(make_swatch_icon(card_hex, 14), theme_title(key), lambda k=key: self._apply_theme(k))
            act.setCheckable(True)
            act.setChecked(self.theme_key == key)
        self.btn_theme.setMenu(m_theme)

        # Мова інтерфейсу
        m_lang = QMenu(self)
        for code, title in (("uk", "Українська"), ("en", "English")):
            act = m_lang.addAction(title, lambda c=code: self._set_language(c))
            act.setCheckable(True)
            act.setChecked(self.lang == code)
        self.btn_lang.setMenu(m_lang)

        # Поділитися
        m_share = QMenu(self)
        m_share.addAction(tr("Копіювати вибрані файли у буфер (Ctrl+C)", "Copy Selected Files to Clipboard (Ctrl+C)"), self.copy_selected_to_clipboard)
        m_share.addAction(tr("Копіювати шлях до файлу", "Copy File Path"), self._copy_selected_paths)
        m_share.addAction(tr("Експортувати JPEG для надсилання…", "Export JPEG for Sharing…"), self.open_export_dialog)
        m_share.addSeparator()
        m_share.addAction(tr("Показати у Провіднику", "Show in Explorer"), self.reveal_in_explorer)
        m_share.addAction(tr("Сертифікат Windows і про програму…", "Windows Certificate & About…"), self.open_certificate_dialog)
        self.btn_share.setMenu(m_share)

    def _build_editor_menu(self) -> None:
        m = QMenu(self)
        editors = find_installed_editors()
        for name, exe_path in editors:
            m.addAction(name, lambda ep=exe_path: self._open_in_editor(ep))
        if editors:
            m.addSeparator()
        m.addAction(tr("Вибрати програму…", "Choose App…"), self._choose_and_open_editor)
        self.btn_inf_editor.setMenu(m)

    def _refresh_all_icons(self) -> None:
        fg = self._fg_hex()
        muted = self._muted_hex()
        ac = self._accent_hex()
        self.btn_sidebar.setIcon(make_icon("sidebar_left", fg, 16))
        self.btn_open.setIcon(make_icon("folder", fg, 16))
        self.btn_ingest.setIcon(make_icon("sdcard", fg, 16))
        self.btn_mode_grid.setIcon(make_icon("grid", fg, 15))
        self.btn_mode_preview.setIcon(make_icon("photo", fg, 15))
        self.btn_mode_convert.setIcon(make_icon("convert", fg, 15))
        self.btn_subfolders.setIcon(make_icon("subfolders", fg, 16))
        self.btn_sort.setIcon(make_icon("sort", fg, 16))
        self.btn_star_filter.setIcon(make_icon("star_fill" if self._rating_only_active() else "star", "#f59e0b" if self._rating_only_active() else fg, 16))
        self.btn_filter.setIcon(make_icon("filter_fill" if self._filter_active() else "filter", ac if self._filter_active() else fg, 16))
        self.lbl_thumb_sm.setPixmap(make_icon("photo", muted, 11).pixmap(11, 11))
        self.lbl_thumb_lg.setPixmap(make_icon("photo", muted, 15).pixmap(15, 15))
        self.btn_fullscreen.setIcon(make_icon("fullscreen_exit" if self.is_fullscreen else "fullscreen", fg, 16))
        self.btn_slideshow.setIcon(make_icon("pause" if self.slideshow_active else "play", ac if self.slideshow_active else fg, 16))
        self.btn_rotate.setIcon(make_icon("rotate_right", fg, 16))
        self.btn_more.setIcon(make_icon("more", fg, 16))
        self.btn_shortcuts.setIcon(make_icon("keyboard", fg, 16))
        self.btn_theme.setIcon(make_icon("palette", fg, 16))
        self.btn_lang.setIcon(make_icon("globe", fg, 16))
        self.btn_share.setIcon(make_icon("share", fg, 16))
        self.btn_info.setIcon(make_icon("sidebar_right", fg, 16))
        self.btn_pv_fs.setIcon(make_icon("fullscreen_exit" if self.is_fullscreen else "fullscreen", "#141414", 14))
        self.hud_fs_btn.setIcon(make_icon("fullscreen_exit" if self.is_fullscreen else "fullscreen", "#f2f3f5", 16))
        self.hud_ss_btn.setIcon(make_icon("pause" if self.slideshow_active else "play", "#f2f3f5", 16))
        self.btn_sb_refresh.setIcon(make_icon("refresh", muted, 14))
        self.btn_info_rot_l.setIcon(make_icon("rotate_left", fg, 14))
        self.btn_info_rot_r.setIcon(make_icon("rotate_right", fg, 14))
        self.btn_info_auto_rot.setIcon(make_icon("wand", fg, 14))
        self.btn_quick_share.setIcon(make_icon("share_up", ac, 14))
        self._build_toolbar_menus()

    def _apply_theme(self, key: str) -> None:
        if key not in THEMES:
            key = "graphite"
        self.theme_key = key
        self.settings.setValue("theme", key)
        _, bg, card, side, fg, muted, accent, is_light = THEMES[key]
        border = "rgba(0,0,0,30)" if is_light else "rgba(255,255,255,26)"
        soft_bg = "rgba(0,0,0,15)" if is_light else "rgba(255,255,255,23)"
        soft_hover = "rgba(0,0,0,28)" if is_light else "rgba(255,255,255,42)"
        seg_bg = "rgba(0,0,0,20)" if is_light else "rgba(255,255,255,20)"
        ac_q = QColor(accent)
        tb_checked_bg = f"rgba({ac_q.red()},{ac_q.green()},{ac_q.blue()},58)"
        seg_on = "#ffffff" if is_light else "rgba(255,255,255,56)"

        self.setStyleSheet(f"""
            QMainWindow, QWidget {{ background: {bg}; color: {fg}; font-family: 'Segoe UI', sans-serif; font-size: 12.5px; }}
            QFrame#TopBar {{ background: {side}; border-bottom: 1px solid {border}; }}
            QLabel#FolderTitle {{ font-size: 13px; font-weight: 700; color: {fg}; background: transparent; }}
            QLabel#FolderSubtitle {{ font-size: 10px; color: {muted}; background: transparent; }}
            QToolButton#TbBtn {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 6px; padding: 3px; color: {fg}; }}
            QToolButton#TbBtn:hover {{ background: {soft_hover}; border-color: {accent}; }}
            QToolButton#TbBtn:checked {{ background: {tb_checked_bg}; border-color: {accent}; }}
            QToolButton#TbBtn::menu-indicator {{ image: none; width: 0px; }}
            QFrame#ModeSegment {{ background: {seg_bg}; border: 1px solid {border}; border-radius: 7px; }}
            QToolButton#SegBtn {{ background: transparent; border: none; border-radius: 5px; }}
            QToolButton#SegBtn:hover {{ background: {soft_hover}; }}
            QToolButton#SegBtn:checked {{ background: {seg_on}; }}
            QLineEdit#SearchBox {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 13px; padding: 4px 10px; font-size: 12px; color: {fg}; }}
            QLineEdit#SearchBox:focus {{ border-color: {accent}; }}
            QFrame#SidebarPanel, QFrame#InfoPanel, QScrollArea#InfoPanel, QWidget#InfoBox {{ background: {side}; border: none; }}
            QTreeWidget {{ background: {side}; border: none; padding: 6px; outline: none; }}
            QTreeWidget::item {{ padding: 3px 4px; border-radius: 6px; }}
            QTreeWidget::item:selected {{ background: rgba(61,140,245,56); color: {fg}; }}
            QFrame#SidebarFooter {{ background: {side}; border-top: 1px solid {border}; }}
            QListWidget {{ background: {bg}; border: none; padding: 8px; outline: none; }}
            QSplitter::handle {{ background: {border}; }}
            QFrame#InfoCard {{ background: {card}; border: 1px solid {border}; border-radius: 9px; }}
            QLabel#InfoTitle {{ font-size: 13.5px; font-weight: 700; color: {fg}; background: transparent; }}
            QLabel#SectionHeader {{ font-size: 10px; font-weight: 700; color: {muted}; letter-spacing: 0.4px; background: transparent; margin-top: 2px; }}
            QLabel#MutedSmall {{ font-size: 11px; color: {muted}; background: transparent; }}
            QFrame#Hairline {{ background: {border}; max-height: 1px; border: none; }}
            QToolButton#StarBtn {{ background: transparent; border: none; border-radius: 4px; }}
            QToolButton#StarBtn:hover {{ background: {soft_bg}; }}
            QPushButton#PillBtn {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 5px; padding: 3px 5px; font-size: 11px; font-weight: 600; color: {fg}; }}
            QPushButton#PillBtn:hover {{ border-color: {accent}; }}
            QPushButton#PillBtn[active="true"] {{ background: #f59e0b; border-color: #f59e0b; color: #111111; }}
            QPushButton#SoftBtn {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 6px; padding: 4px 8px; font-size: 11.5px; font-weight: 600; color: {fg}; }}
            QToolButton#SoftBtn {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 6px; padding: 4px 18px 4px 8px; font-size: 11.5px; font-weight: 600; color: {fg}; }}
            QPushButton#SoftBtn:hover, QToolButton#SoftBtn:hover {{ background: {soft_hover}; border-color: {accent}; }}
            QToolButton#SoftBtn::menu-indicator {{ subcontrol-position: right center; padding-right: 4px; }}
            QPushButton#LinkBtn {{ background: transparent; border: none; color: {accent}; font-size: 11px; font-weight: 600; padding: 0; }}
            QPushButton#FlatBtn {{ background: transparent; border: none; color: {fg}; font-size: 12px; padding: 2px 4px; text-align: left; }}
            QPushButton#FlatBtn:hover {{ color: {accent}; }}
            QToolButton#FlatIconBtn {{ background: transparent; border: none; border-radius: 4px; }}
            QToolButton#FlatIconBtn:hover {{ background: {soft_bg}; }}
            QFrame#StatusBarFrame {{ background: {side}; border-top: 1px solid {border}; }}
            QLabel#StatusText {{ font-size: 11.5px; color: {muted}; background: transparent; }}
            QPushButton#PrimaryPill {{ background: {accent}; border: 1px solid {accent}; border-radius: 6px; padding: 4px 11px; font-size: 11.5px; font-weight: 700; color: #ffffff; }}
            QPushButton#PrimaryPill:hover {{ background: {accent}; border-color: #ffffff; }}
            QPushButton#StatusBtn {{ background: {soft_bg}; border: 1px solid {border}; border-radius: 6px; padding: 4px 9px; font-size: 11.5px; color: {fg}; }}
            QPushButton#StatusBtn:hover {{ border-color: {accent}; }}
            QFrame#PreviewHUD {{ background: rgba(24,25,28,235); border: 1px solid rgba(255,255,255,36); border-radius: 12px; }}
            QToolButton#HudBtn {{ background: transparent; border: none; border-radius: 5px; padding: 3px; }}
            QToolButton#HudBtn:hover {{ background: rgba(255,255,255,42); }}
            QPushButton#HudPill, QToolButton#HudPillBtn {{ background: rgba(255,255,255,46); border: none; border-radius: 5px; padding: 3px 7px; font-size: 11px; font-weight: 700; color: #ffffff; }}
            QPushButton#HudPill:hover, QToolButton#HudPillBtn:hover {{ background: {accent}; }}
            QToolButton#HudPillBtn::menu-indicator {{ image: none; width: 0px; }}
            QToolButton#PvCloseBtn {{ background: rgba(240,240,242,225); border: none; border-radius: 14px; }}
            QToolButton#PvCloseBtn:hover {{ background: #ffffff; }}
            QProgressBar {{ background: {soft_bg}; border: none; border-radius: 5px; }}
            QProgressBar::chunk {{ background: {accent}; border-radius: 5px; }}
            QMenu {{ background: {card}; color: {fg}; border: 1px solid {border}; border-radius: 8px; padding: 4px; }}
            QMenu::item {{ padding: 5px 18px 5px 10px; border-radius: 5px; }}
            QMenu::item:selected {{ background: {accent}; color: #ffffff; }}
            QSlider::groove:horizontal {{ height: 4px; background: {soft_bg}; border-radius: 2px; }}
            QSlider::handle:horizontal {{ width: 12px; height: 12px; margin: -4px 0; border-radius: 6px; background: #ffffff; border: 1px solid {border}; }}
            QLineEdit, QComboBox, QSpinBox, QTextEdit {{ background: {card}; color: {fg}; border: 1px solid {border}; border-radius: 6px; padding: 4px 8px; }}
        """)
        self._last_color_dot_state = None
        self._refresh_all_icons()
        self._populate_sidebar()
        self._update_color_dots()
        self.grid.viewport().update()

    # -----------------------------------------------------------------------
    # Перемикачі інтерфейсу
    # -----------------------------------------------------------------------

    def _toggle_sidebar(self) -> None:
        vis = not self.sidebar_panel.isVisible()
        self.sidebar_panel.setVisible(vis)
        self.btn_sidebar.setChecked(vis)

    def _toggle_info(self) -> None:
        vis = not self.info_scroll.isVisible()
        self.info_scroll.setVisible(vis)
        self.btn_info.setChecked(vis)
        if vis:
            self._on_selection_changed()

    def _set_language(self, lang: str) -> None:
        if lang not in ("uk", "en"):
            return
        global CURRENT_LANG
        self.lang = lang
        CURRENT_LANG = lang
        self.settings.setValue("language", lang)
        self._retranslate_ui()

    def _retranslate_ui(self) -> None:
        self.btn_sidebar.setToolTip(tr("Диски й папки", "Drives & Folders"))
        self.btn_open.setToolTip(tr("Відкрити папку (Ctrl+O)", "Open Folder (Ctrl+O)"))
        self.btn_ingest.setToolTip(tr("Імпорт з карти пам'яті (Ctrl+Shift+I)", "Import from Memory Card (Ctrl+Shift+I)"))
        self.btn_mode_grid.setToolTip(tr("Сітка", "Grid"))
        self.btn_mode_preview.setToolTip(tr("Перегляд (Space / Enter)", "Preview (Space / Enter)"))
        self.btn_mode_convert.setToolTip(tr("Конвертація / Експорт", "Convert / Export"))
        self.btn_subfolders.setToolTip(tr("Включати підпапки", "Include Subfolders"))
        self.btn_sort.setToolTip(tr("Сортування", "Sort"))
        self.btn_star_filter.setToolTip(tr("Тільки фото з зірочками (за рейтингом)", "Only rated photos"))
        self.btn_filter.setToolTip(tr("Фільтр", "Filter"))
        self.btn_fullscreen.setToolTip(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.btn_slideshow.setToolTip(tr("Слайдшоу (S)", "Slideshow (S)"))
        self.btn_rotate.setToolTip(tr("Поворот і автоповорот", "Rotate & Auto-Orient"))
        self.btn_more.setToolTip(tr("Дії", "Actions"))
        self.btn_shortcuts.setToolTip(tr("Гарячі клавіші (Ctrl+,)", "Keyboard Shortcuts (Ctrl+,)"))
        self.btn_theme.setToolTip(tr("Вибір теми оформлення", "Choose theme"))
        self.btn_lang.setToolTip(tr("Мова / Language", "Language"))
        self.btn_share.setToolTip(tr("Поділитися / Надіслати", "Share"))
        self.btn_info.setToolTip(tr("Панель інформації (I)", "Inspector (I)"))
        self.search_edit.setPlaceholderText(tr("Ім'я, ключові слова, камера", "Name, keywords, camera"))

        self.btn_sb_open.setText(tr("Відкрити…", "Open…"))
        self.btn_sb_refresh.setToolTip(tr("Оновити диски", "Refresh drives"))
        self.btn_pv_fs_exit.setText(tr("Вийти з повного екрана (Esc)", "Exit Fullscreen (Esc)"))
        self.btn_pv_fs.setToolTip(tr("Вийти з повного екрана (F)", "Exit fullscreen (F)") if self.is_fullscreen else tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.btn_pv_close.setToolTip(tr("Закрити перегляд (Esc)", "Close preview (Esc)"))
        self.hud_tag_btn.setToolTip(tr("Позначити / зняти (T)", "Tag / Untag (T)"))
        self.btn_hrl.setToolTip(tr("Повернути ліворуч 90° ([)", "Rotate left 90° ([)"))
        self.btn_hrr.setToolTip(tr("Повернути праворуч 90° (])", "Rotate right 90° (])"))
        self.btn_hau.setToolTip(tr("Автоповорот (Alt+R)", "Auto-orient (Alt+R)"))
        self.btn_zo.setToolTip(tr("Зменшити (-)", "Zoom out (-)"))
        self.btn_zi.setToolTip(tr("Збільшити (+)", "Zoom in (+)"))
        self.btn_hcp.setToolTip(tr("Копіювати у буфер (Ctrl+C)", "Copy to clipboard (Ctrl+C)"))
        self.btn_hcf.setToolTip(tr("Копіювати в папку…", "Copy to folder…"))
        self.btn_hmf.setToolTip(tr("Перемістити в папку…", "Move to folder…"))
        self.btn_hex.setToolTip(tr("Експортувати фото…", "Export photo…"))
        self.btn_hsh.setToolTip(tr("Поділитися / Відкрити…", "Share…"))
        self.btn_htr.setToolTip(tr("У Кошик (Delete)", "Move to Trash (Delete)"))
        self.hud_ss_btn.setToolTip(tr("Зупинити слайдшоу (S)", "Stop slideshow (S)") if self.slideshow_active else tr("Запустити слайдшоу (S)", "Start slideshow (S)"))
        self.hud_ss_int_btn.setText(f"{self.slideshow_interval_sec}{tr('с', 's')}")
        self.hud_ss_int_btn.setToolTip(tr("Інтервал слайдшоу", "Slideshow interval"))
        self.hud_fs_btn.setToolTip(tr("Вийти з повного екрана (F)", "Exit fullscreen (F)") if self.is_fullscreen else tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.hud_zoom_btn.setText(f"{int(round(self.zoom_view._zoom * 100))}%" if self.zoom_view._zoom > 1.03 else tr("Вмістити", "Fit"))

        for key, btn in list(self.info_label_btns.items()):
            btn.setToolTip(label_title(key))
        for key, btn in self.hud_label_btns.items():
            btn.setToolTip(label_title(key))

        self.chk_tag.setText(tr("Позначено", "Tagged"))
        self.lbl_eval.setText(tr("Оцінити фото", "Rate photo"))
        self.lbl_rf.setText(tr("ПОКАЗАТИ ЗА РЕЙТИНГОМ", "FILTER BY RATING"))
        self.btn_rf_all.setText(tr("Усі", "All"))
        self.lbl_rot_sec.setText(tr("ПОВОРОТ", "ROTATION"))
        self.btn_info_rot_l.setToolTip(tr("Повернути ліворуч 90° ([)", "Rotate left 90° ([)"))
        self.btn_info_rot_r.setToolTip(tr("Повернути праворуч 90° (])", "Rotate right 90° (])"))
        self.btn_info_auto_rot.setText(tr(" Автоповорот", " Auto-Orient"))
        self.lbl_share_sec.setText(tr("ШВИДКЕ НАДСИЛАННЯ", "QUICK SHARE"))
        self.btn_quick_share.setText(tr(" Поділитися / Копіювати…", " Share / Copy…"))
        self.lbl_file_sec.setText(tr("ФАЙЛ", "FILE"))
        self.lbl_exif_sec.setText(tr("ЗЙОМКА", "CAPTURE"))
        self.lbl_iptc_sec.setText(tr("ОПИС (IPTC)", "DESCRIPTION (IPTC)"))
        self.btn_edit_iptc.setText(tr("Редагувати…", "Edit…"))
        self.btn_inf_export.setText(tr("Експорт…", "Export…"))
        self.btn_inf_editor.setText(tr("Редактор", "Editor"))
        self.btn_inf_explorer.setText(tr("Провідник", "Explorer"))

        self.btn_sb_copy.setText(tr("Копіювати в…", "Copy to…"))
        self.btn_sb_move.setText(tr("Перемістити в…", "Move to…"))
        self.btn_sb_newfolder.setText(tr("Нова папка…", "New Folder…"))

        self.conv_head.setText(tr("Конвертація та експорт фото", "Convert & Export Photos"))
        self.conv_src_lbl.setText(tr("Джерело:", "Source:"))
        idx_src = self.conv_src_combo.currentIndex()
        self.conv_src_combo.clear()
        self.conv_src_combo.addItems([tr("Вибрані фото", "Selected photos"), tr("Позначені фото", "Tagged photos"), tr("Усі видимі фото", "All visible photos")])
        self.conv_src_combo.setCurrentIndex(max(0, idx_src))
        self.conv_fmt_lbl.setText(tr("Формат:", "Format:"))
        self.conv_size_lbl.setText(tr("Розмір (довга сторона):", "Size (long edge):"))
        idx_sz = self.conv_size_combo.currentIndex()
        self.conv_size_combo.clear()
        self.conv_size_combo.addItems([tr("Оригінал", "Original"), "4000 px", "2560 px", "1920 px", "1280 px"])
        self.conv_size_combo.setCurrentIndex(max(0, idx_sz))
        self.conv_quality_lbl.setText(tr("Якість:", "Quality:"))
        self.conv_go_btn.setText(tr("Обрати папку й експортувати…", "Choose Folder & Export…"))

        self._update_slideshow_ui()
        self._build_editor_menu()
        self._refresh_all_icons()
        self._populate_sidebar()
        self._update_folder_header()
        self._update_status_bar()
        self._on_selection_changed()
        self.grid.viewport().update()

    def set_tab(self, idx: int) -> None:
        if idx == 1 and not self.selected_media() and self.visible:
            self.grid.setCurrentRow(0)
        if idx != 1:
            if self.slideshow_active:
                self.stop_slideshow(silent=True)
            if self.is_fullscreen:
                self.exit_fullscreen()
        self.stack.setCurrentIndex(idx)
        for i, b in enumerate((self.btn_mode_grid, self.btn_mode_preview, self.btn_mode_convert)):
            b.setChecked(i == idx)
        if idx == 1:
            self._thumb_scroll_timer.stop()
            self.thumb_pool.clear()
            self._thumb_pending.clear()
            self._load_preview_current()
        elif idx == 0:
            self._thumb_scroll_timer.start()
            self._on_selection_changed()

    def _toggle_subfolders(self) -> None:
        self.include_subfolders = self.btn_subfolders.isChecked()
        if self.current_folder:
            self.open_folder(self.current_folder)

    def _set_sort(self, key: str) -> None:
        self.sort_key = key
        self._build_toolbar_menus()
        self.refresh_grid()

    def _set_sort_dir(self, asc: bool) -> None:
        self.sort_asc = asc
        self._build_toolbar_menus()
        self.refresh_grid()

    def _set_media_filter(self, val: str) -> None:
        self.media_filter = val
        self._refresh_all_icons()
        self.refresh_grid()

    def _set_tag_filter(self, val: str) -> None:
        self.tag_filter = val
        self._refresh_all_icons()
        self.refresh_grid()

    def _set_min_rating(self, val: int) -> None:
        self.min_rating = val
        self.exact_rating = None
        self._refresh_all_icons()
        self.refresh_grid()

    def _set_label_filter(self, val: Optional[str]) -> None:
        self.label_filter = val
        self._refresh_all_icons()
        self.refresh_grid()

    # -----------------------------------------------------------------------
    # Сайдбар (диски Windows із кольоровими бейджами + Обране)
    # -----------------------------------------------------------------------

    def _populate_sidebar(self) -> None:
        self.tree.clear()
        fg = self._fg_hex()
        muted = self._muted_hex()

        drives_root = QTreeWidgetItem([tr("ДИСКИ ТА НОСІЇ", "DRIVES & VOLUMES")])
        drives_root.setFlags(Qt.ItemFlag.ItemIsEnabled)
        drives_root.setFont(0, QFont("Segoe UI", 9, QFont.Weight.Bold))
        self.tree.addTopLevelItem(drives_root)

        if os.name == "nt":
            for letter in string.ascii_uppercase:
                rp = f"{letter}:\\"
                if os.path.exists(rp):
                    try:
                        usage = shutil.disk_usage(rp)
                        sub = tr(f"{fmt_size(usage.free)} вільно з {fmt_size(usage.total)}", f"{fmt_size(usage.free)} free of {fmt_size(usage.total)}")
                    except Exception:
                        sub = ""
                    ico_name, badge, col_hex = detect_drive_style(rp)
                    node = QTreeWidgetItem([""])
                    node.setData(0, Qt.ItemDataRole.UserRole, rp)
                    node.setChildIndicatorPolicy(QTreeWidgetItem.ChildIndicatorPolicy.ShowIndicator)
                    drives_root.addChild(node)
                    row_w = DriveRowWidget(ico_name, tr(f"Диск {letter}:", f"Drive {letter}:"), badge, sub, col_hex, fg, muted)
                    self.tree.setItemWidget(node, 0, row_w)
        else:
            ico_name, badge, col_hex = detect_drive_style("/")
            node = QTreeWidgetItem([""])
            node.setData(0, Qt.ItemDataRole.UserRole, "/")
            node.setChildIndicatorPolicy(QTreeWidgetItem.ChildIndicatorPolicy.ShowIndicator)
            drives_root.addChild(node)
            self.tree.setItemWidget(node, 0, DriveRowWidget(ico_name, tr("Корінь /", "Root /"), badge, "", col_hex, fg, muted))
        drives_root.setExpanded(True)

        fav_root = QTreeWidgetItem([tr("ОБРАНЕ", "FAVORITES")])
        fav_root.setFlags(Qt.ItemFlag.ItemIsEnabled)
        fav_root.setFont(0, QFont("Segoe UI", 9, QFont.Weight.Bold))
        self.tree.addTopLevelItem(fav_root)
        home = Path.home()
        folder_col = "#c98a24" if THEMES[self.theme_key][7] else "#e6b34c"
        for title, ico_name, sub_path in [
            (tr("Домівка", "Home"), "home", home),
            (tr("Зображення", "Pictures"), "photo", home / "Pictures"),
            (tr("Робочий стіл", "Desktop"), "desktop", home / "Desktop"),
            (tr("Завантаження", "Downloads"), "downloads", home / "Downloads"),
            (tr("Документи", "Documents"), "documents", home / "Documents"),
        ]:
            if sub_path.exists():
                n = self._add_folder_node(fav_root, title, str(sub_path), ico_name, folder_col)
                n.setData(0, Qt.ItemDataRole.UserRole, str(sub_path))
        fav_root.setExpanded(True)

    def _add_folder_node(
        self, parent: QTreeWidgetItem, title: str, path: str, icon_name: str = "folder", color_hex: Optional[str] = None
    ) -> QTreeWidgetItem:
        col = color_hex or ("#c98a24" if THEMES[self.theme_key][7] else "#e6b34c")
        node = QTreeWidgetItem([title])
        node.setIcon(0, make_icon(icon_name, col, 15))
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
            for d in subdirs[:250]:
                self._add_folder_node(item, d.name, str(d))
        except Exception:
            pass

    def _on_tree_clicked(self, item: QTreeWidgetItem) -> None:
        path = item.data(0, Qt.ItemDataRole.UserRole)
        if path and os.path.isdir(path):
            self.open_folder(Path(path))

    def _show_folder_context_menu(self, pos: QPoint) -> None:
        item = self.tree.itemAt(pos)
        if item is None:
            return
        p = item.data(0, Qt.ItemDataRole.UserRole)
        if not p or not os.path.isdir(p):
            return
        folder = Path(p)
        m = QMenu(self)
        m.addAction(tr("Відкрити папку", "Open Folder"), lambda: self.open_folder(folder))
        m.addAction(tr("Нова папка тут…", "New Folder Here…"), lambda: self._prompt_new_folder(folder))
        tagged = self._tagged_items()
        if tagged:
            m.addSeparator()
            m.addAction(tr(f"Копіювати позначені сюди ({len(tagged)})", f"Copy Tagged Here ({len(tagged)})"), lambda: self._run_transfer([x.path for x in tagged], folder, False))
            m.addAction(tr(f"Перемістити позначені сюди ({len(tagged)})", f"Move Tagged Here ({len(tagged)})"), lambda: self._run_transfer([x.path for x in tagged], folder, True))
        m.addSeparator()
        m.addAction(tr("Показати у Провіднику", "Show in Explorer"), lambda: self._reveal_path(folder))
        m.exec(self.tree.viewport().mapToGlobal(pos))

    # -----------------------------------------------------------------------
    # Завантаження папки, сортування, фільтрація
    # -----------------------------------------------------------------------

    def _update_folder_header(self) -> None:
        if self.current_folder:
            self.lbl_folder_title.setText(self.current_folder.name or str(self.current_folder))
            self.lbl_folder_path.setText(str(self.current_folder.parent))
            self.setWindowTitle(f"PhotoSort — {self.current_folder.name}")
        else:
            self.lbl_folder_title.setText("PhotoSort")
            self.lbl_folder_path.setText(tr("Оберіть папку або диск", "Choose a folder or drive"))
            self.setWindowTitle(f"PhotoSort {APP_VERSION} — Windows {get_arch_label()}")

    def choose_folder(self) -> None:
        folder = QFileDialog.getExistingDirectory(self, tr("Виберіть папку з фотографіями або відео", "Select a folder with photos or videos"))
        if folder:
            self.open_folder(Path(folder))

    def open_folder(self, folder: Path) -> None:
        self.current_folder = folder
        self.settings.setValue("lastFolder", str(folder))
        self._update_folder_header()
        if self.stack.currentIndex() == 1:
            self.set_tab(0)

        self.items.clear()
        self.item_by_path.clear()
        self._folder_gen += 1
        self.thumb_pool.clear()
        self.preview_pool.clear()
        self.thumb_cache.clear()
        self._thumb_pending.clear()
        self.preview_cache.clear()
        self._preview_pending.clear()

        try:
            iterator = folder.rglob("*") if self.include_subfolders else folder.iterdir()
            for entry in iterator:
                if not entry.is_file():
                    continue
                ext = entry.suffix.lower()
                if ext not in ALL_MEDIA_EXTS:
                    continue
                try:
                    st = entry.stat()
                except Exception:
                    continue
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
            QMessageBox.warning(self, tr("Помилка", "Error"), tr(f"Не вдалося відкрити папку:\n{e}", f"Could not open folder:\n{e}"))

        self.refresh_grid()

    def refresh_grid(self) -> None:
        q = self.search_text.strip().lower()
        res: List[MediaItem] = []
        for it in self.items:
            if self.media_filter == "photos" and it.is_video:
                continue
            if self.media_filter == "videos" and not it.is_video:
                continue
            if self.tag_filter == "tagged" and not it.ann.tagged:
                continue
            if self.tag_filter == "untagged" and it.ann.tagged:
                continue
            if self.label_filter and it.ann.label != self.label_filter:
                continue
            if self.exact_rating is not None:
                if it.ann.rating != self.exact_rating:
                    continue
            elif self.min_rating > 0:
                if it.ann.rating < self.min_rating:
                    continue
            if q:
                hay = " ".join([
                    it.name.lower(),
                    (it.meta.camera or "").lower(),
                    (it.meta.lens or "").lower(),
                    " ".join(it.ann.keywords).lower(),
                    it.ann.caption.lower(),
                ])
                if q not in hay:
                    continue
            res.append(it)

        label_order = {k: i for i, (k, _, _) in enumerate(COLOR_LABELS)}
        key_funcs = {
            "capture_date": lambda x: (x.meta.capture_ts or x.mtime, x.name.lower()),
            "name": lambda x: x.name.lower(),
            "mod_date": lambda x: x.mtime,
            "size": lambda x: x.size,
            "rating": lambda x: (x.ann.rating, x.name.lower()),
            "label": lambda x: (label_order.get(x.ann.label, 0), x.name.lower()),
            "type": lambda x: (x.ext, x.name.lower()),
            "tagged_first": lambda x: (0 if x.ann.tagged else 1, x.name.lower()),
        }
        res.sort(key=key_funcs.get(self.sort_key, key_funcs["name"]), reverse=not self.sort_asc)

        prev_sel = {x.path for x in self.selected_media()}
        self.visible = res
        self.row_by_path.clear()
        self._folder_gen += 1
        self.thumb_pool.clear()
        self._thumb_pending.clear()
        self.grid.blockSignals(True)
        self.grid.clear()
        for idx, it in enumerate(self.visible):
            li = QListWidgetItem()
            li.setData(Qt.ItemDataRole.UserRole, str(it.path))
            li.setData(ROLE_MEDIA_ITEM, it)
            key = str(it.path)
            self.row_by_path[key] = idx
            if key in self.thumb_cache:
                li.setData(ROLE_PIXMAP, self.thumb_cache[key])
                self.thumb_cache.move_to_end(key)
            self.grid.addItem(li)
            if it.path in prev_sel:
                li.setSelected(True)
        self.grid.blockSignals(False)

        self._update_status_bar()
        self._update_rating_filter_ui()
        self._on_selection_changed()
        if self.stack.currentIndex() != 1:
            self._thumb_scroll_timer.start()

    def _queue_visible_thumbs(self) -> None:
        if self.stack.currentIndex() == 1 or not self.visible:
            return
        vp = self.grid.viewport()
        vw, vh = vp.width(), vp.height()
        if vw < 10 or vh < 10:
            first_row, last_row = 0, min(len(self.visible) - 1, 40)
        else:
            top_idx = self.grid.indexAt(QPoint(16, 16))
            bot_idx = self.grid.indexAt(QPoint(max(16, vw - 24), max(16, vh - 16)))
            first_row = top_idx.row() if top_idx.isValid() else 0
            last_row = bot_idx.row() if bot_idx.isValid() else min(len(self.visible) - 1, first_row + 48)
        start = max(0, first_row - 24)
        end = min(len(self.visible) - 1, last_row + 24)
        gen = self._folder_gen
        target_sz = min(480, max(self.thumb_size * 2, 280))
        for row in range(start, end + 1):
            it = self.visible[row]
            if it.is_video:
                continue
            key = str(it.path)
            if key in self.thumb_cache or key in self._thumb_pending:
                continue
            self._thumb_pending.add(key)
            is_stale = lambda g=gen: (g != self._folder_gen) or (self.stack.currentIndex() == 1)
            worker = ThumbWorker(it.path, target_sz, it.ann.rotation, gen, is_stale, self.thumb_signals)
            self.thumb_pool.start(worker)

    def _on_thumb_loaded(self, path_str: str, gen: int, qimg: QImage, meta: PhotoMeta) -> None:
        self._thumb_pending.discard(path_str)
        if gen != self._folder_gen or qimg.isNull():
            return
        mi = self.item_by_path.get(path_str)
        if mi is not None and meta:
            mi.meta = meta
        pm = QPixmap.fromImage(qimg)
        self.thumb_cache[path_str] = pm
        self.thumb_cache.move_to_end(path_str)
        while len(self.thumb_cache) > 450:
            self.thumb_cache.popitem(last=False)
        row = self.row_by_path.get(path_str)
        if row is not None:
            li = self.grid.item(row)
            if li is not None:
                li.setData(ROLE_PIXMAP, pm)
                if self.stack.currentIndex() != 1:
                    self.grid.update(self.grid.model().index(row, 0))
        if self.info_scroll.isVisible():
            sel = self.selected_media()
            if len(sel) == 1 and str(sel[0].path) == path_str:
                self._populate_inspector_meta(sel[0])

    def _on_thumb_size_changed(self, val: int) -> None:
        self.thumb_size = val
        self.settings.setValue("thumbSize", val)
        self.grid.doItemsLayout()
        self.grid.viewport().update()
        self._thumb_scroll_timer.start()

    def _on_search(self, text: str) -> None:
        self.search_text = text
        self.refresh_grid()

    # -----------------------------------------------------------------------
    # Виділення, позначки, рейтинг, мітки, інспектор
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

    def _update_color_dots(self) -> None:
        sel = self.selected_media()
        cur_label = sel[0].ann.label if len(sel) == 1 else "none"
        self.lbl_color_name.setText(label_title(cur_label) if cur_label != "none" else "")
        state = (cur_label, self.theme_key)
        if state == self._last_color_dot_state:
            return
        self._last_color_dot_state = state
        border_on = "#111111" if THEMES[self.theme_key][7] else "#ffffff"
        for key, btn in list(self.info_label_btns.items()):
            hx = btn.property("hex")
            ring = f"2px solid {border_on}" if cur_label == key else "1px solid rgba(255,255,255,58)"
            btn.setStyleSheet(f"background: {hx}; border-radius: 9px; border: {ring};")
        for key, btn in self.hud_label_btns.items():
            hx = btn.property("hex")
            ring = "2px solid #ffffff" if cur_label == key else "1px solid rgba(255,255,255,64)"
            btn.setStyleSheet(f"background: {hx}; border-radius: 8px; border: {ring};")

    def _update_rating_filter_ui(self) -> None:
        self.btn_rf_all.setVisible(self._rating_only_active())
        for key, btn in self.rf_btns.items():
            active = (key is None and self.min_rating == 1 and self.exact_rating is None) or (key is not None and self.exact_rating == key)
            btn.setProperty("active", "true" if active else "false")
            btn.style().unpolish(btn)
            btn.style().polish(btn)
        self.btn_star_filter.setChecked(self._rating_only_active())
        self.btn_star_filter.setIcon(make_icon("star_fill" if self._rating_only_active() else "star", "#f59e0b" if self._rating_only_active() else self._fg_hex(), 16))
        self.btn_filter.setIcon(make_icon("filter_fill" if self._filter_active() else "filter", self._accent_hex() if self._filter_active() else self._fg_hex(), 16))

    def _update_status_bar(self) -> None:
        vis_n = len(self.visible)
        tot_n = len(self.items)
        self.lbl_files_count.setText(
            tr(f"Файлів: {vis_n}", f"Files: {vis_n}")
            + ((tr(f" з {tot_n}", f" of {tot_n}")) if vis_n != tot_n else "")
        )
        sel_n = len(self.selected_media())
        self.lbl_sel_count.setText(tr(f"Вибрано: {sel_n}", f"Selected: {sel_n}"))
        tag_n = len(self._tagged_items())
        show_tag_actions = tag_n > 0
        self.status_sep.setVisible(show_tag_actions)
        self.btn_sb_select_tagged.setVisible(show_tag_actions)
        self.btn_sb_copy.setVisible(show_tag_actions)
        self.btn_sb_move.setVisible(show_tag_actions)
        self.btn_sb_newfolder.setVisible(show_tag_actions)
        if show_tag_actions:
            self.btn_sb_select_tagged.setText(tr(f"Вибрати позначені ({tag_n})", f"Select Tagged ({tag_n})"))

    def _clear_grid_layout(self, layout: QGridLayout) -> None:
        while layout.count():
            child = layout.takeAt(0)
            w = child.widget()
            if w is not None:
                w.hide()
                w.setParent(None)
                w.deleteLater()

    def _add_kv_rows(self, layout: QGridLayout, rows: List[Tuple[str, Optional[str]]]) -> None:
        self._clear_grid_layout(layout)
        muted = self._muted_hex()
        fg = self._fg_hex()
        r_idx = 0
        for k, v in rows:
            if not v:
                continue
            lk = QLabel(k)
            lk.setStyleSheet(f"color: {muted}; font-size: 11.5px; background: transparent;")
            lv = QLabel(v)
            lv.setStyleSheet(f"color: {fg}; font-size: 11.5px; background: transparent;")
            lv.setWordWrap(True)
            lv.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            layout.addWidget(lk, r_idx, 0, Qt.AlignmentFlag.AlignTop)
            layout.addWidget(lv, r_idx, 1, Qt.AlignmentFlag.AlignTop)
            r_idx += 1

    def _populate_inspector_meta(self, it: MediaItem) -> None:
        m = it.meta
        type_str = it.ext + (" (RAW)" if it.is_raw else (tr(" (Відео)", " (Video)") if it.is_video else ""))
        self._add_kv_rows(self.file_grid, [
            (tr("Тип", "Type"), type_str),
            (tr("Розмір", "Size"), fmt_size(it.size)),
            (tr("Розміри", "Dimensions"), m.dimensions),
            (tr("Поворот", "Rotation"), f"{it.ann.rotation}°" if (not it.is_video and it.ann.rotation) else None),
            (tr("Змінено", "Modified"), fmt_date(it.mtime)),
            (tr("Папка", "Folder"), it.path.parent.name),
        ])
        exif_rows = [
            (tr("Дата", "Date"), fmt_date(m.capture_ts) if m.capture_ts else m.capture_date),
            (tr("Камера", "Camera"), m.camera),
            (tr("Об'єктив", "Lens"), m.lens),
            (tr("Витримка", "Shutter"), m.shutter_text),
            (tr("Діафрагма", "Aperture"), f"f/{m.f_number:.1f}" if m.f_number else None),
            ("ISO", str(m.iso) if m.iso else None),
            (tr("Фокусна", "Focal"), f"{m.focal_length:.0f} {tr('мм', 'mm')}" if m.focal_length else None),
        ]
        has_exif = any(v for _, v in exif_rows)
        self.lbl_exif_sec.setVisible(has_exif)
        self._add_kv_rows(self.exif_grid, exif_rows if has_exif else [])
        self._add_kv_rows(self.iptc_grid, [
            (tr("Підпис", "Caption"), it.ann.caption or None),
            (tr("Ключові слова", "Keywords"), ", ".join(it.ann.keywords) if it.ann.keywords else None),
            (tr("Автор", "Creator"), it.ann.creator or None),
            (tr("Копірайт", "Copyright"), it.ann.copyright or None),
        ])
        self.btn_info_rot_0.setVisible(not it.is_video and it.ann.rotation % 360 != 0)
        if self.stack.currentIndex() == 1:
            self._update_hud_info(it)

    def _on_selection_changed(self) -> None:
        sel = self.selected_media()
        self._update_status_bar()
        self._update_color_dots()
        if not self.info_scroll.isVisible():
            return
        if not sel:
            self.info_title.setText(tr("Немає вибраного файлу", "No file selected"))
            self.chk_tag.setChecked(False)
            for b in self.star_btns:
                b.setIcon(QIcon(make_star_pixmap(False, 18, "#6c7380")))
            self._clear_grid_layout(self.file_grid)
            self._clear_grid_layout(self.exif_grid)
            self._clear_grid_layout(self.iptc_grid)
            self.lbl_exif_sec.setVisible(False)
            self.btn_info_rot_0.setVisible(False)
            return
        if len(sel) > 1:
            self.info_title.setText(tr(f"Вибрано файлів: {len(sel)}", f"Selected files: {len(sel)}"))
            self.chk_tag.setChecked(all(x.ann.tagged for x in sel))
            for b in self.star_btns:
                b.setIcon(QIcon(make_star_pixmap(False, 18, "#6c7380")))
            self._clear_grid_layout(self.file_grid)
            self._clear_grid_layout(self.exif_grid)
            self._clear_grid_layout(self.iptc_grid)
            self.lbl_exif_sec.setVisible(False)
            self.btn_info_rot_0.setVisible(False)
            return

        it = sel[0]
        self.info_title.setText(it.name)
        self.chk_tag.setChecked(it.ann.tagged)
        for i, b in enumerate(self.star_btns, start=1):
            filled = i <= it.ann.rating
            b.setIcon(QIcon(make_star_pixmap(filled, 18, "#f59e0b" if filled else "#6c7380")))
        self._populate_inspector_meta(it)

    def _update_hud_info(self, it: MediaItem) -> None:
        idx = self.grid.currentRow() + 1
        self.hud_name.setText(it.name)
        self.hud_index.setText(f"{idx} / {len(self.visible)}")
        self.hud_tag_btn.setIcon(make_icon("check_on" if it.ann.tagged else "check_off", self._accent_hex() if it.ann.tagged else "#d1d5db", 16))
        for i, b in enumerate(self.hud_stars, start=1):
            filled = i <= it.ann.rating
            b.setIcon(QIcon(make_star_pixmap(filled, 14, "#f59e0b" if filled else "#9ca3af")))
        exif_parts = [p for p in (it.meta.camera, it.meta.lens, it.meta.exposure_line or None) if p]
        self.hud_exif.setText("  |  ".join(exif_parts))
        self.hud_exif.setVisible(bool(exif_parts))
        self._update_color_dots()

    def _notify_annotation_changed(self, sel: List[MediaItem]) -> None:
        self._update_status_bar()
        if self.stack.currentIndex() == 1:
            if len(sel) == 1:
                self._update_hud_info(sel[0])
        else:
            self.grid.viewport().update()
        if self.info_scroll.isVisible():
            self._on_selection_changed()

    def _toggle_tag_by_path(self, path_str: str) -> None:
        mi = self.item_by_path.get(path_str)
        if not mi:
            return
        mi.ann.tagged = not mi.ann.tagged
        write_xmp_async(mi.path, mi.ann)
        self._update_status_bar()
        if self.stack.currentIndex() != 1:
            self.grid.viewport().update()
        if self.info_scroll.isVisible() and mi in self.selected_media():
            self._on_selection_changed()

    def toggle_tag_selected(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        all_tagged = all(x.ann.tagged for x in sel)
        for it in sel:
            it.ann.tagged = not all_tagged
            write_xmp_async(it.path, it.ann)
        self._notify_annotation_changed(sel)

    def select_tagged(self) -> None:
        self.grid.clearSelection()
        first = None
        for i, it in enumerate(self.visible):
            if it.ann.tagged:
                self.grid.item(i).setSelected(True)
                if first is None:
                    first = i
        if first is not None:
            self.grid.setCurrentRow(first)
            self.grid.scrollToItem(self.grid.item(first))
        self._on_selection_changed()

    def invert_selection(self) -> None:
        for i in range(self.grid.count()):
            li = self.grid.item(i)
            li.setSelected(not li.isSelected())
        self._on_selection_changed()

    def clear_all_tags(self) -> None:
        for it in self.items:
            if it.ann.tagged:
                it.ann.tagged = False
                write_xmp_async(it.path, it.ann)
        self._notify_annotation_changed(self.selected_media())

    def toggle_star_filter(self) -> None:
        if self._rating_only_active():
            self.reset_filters()
        else:
            self.min_rating = 1
            self.exact_rating = None
            self.sort_key = "rating"
            self.sort_asc = False
            self.refresh_grid()

    def show_only_rating(self, exact: Optional[int]) -> None:
        if exact is None:
            if self.min_rating == 1 and self.exact_rating is None:
                self.reset_filters()
                return
            self.min_rating = 1
            self.exact_rating = None
        else:
            if self.exact_rating == exact:
                self.reset_filters()
                return
            self.min_rating = 0
            self.exact_rating = exact
        self.sort_key = "rating"
        self.sort_asc = False
        self.refresh_grid()

    def reset_filters(self) -> None:
        self.media_filter = "all"
        self.tag_filter = "all"
        self.label_filter = None
        self.min_rating = 0
        self.exact_rating = None
        self._refresh_all_icons()
        self.refresh_grid()

    def set_rating_selected(self, rating: int) -> None:
        sel = self.selected_media()
        if not sel:
            return
        for it in sel:
            it.ann.rating = 0 if (len(sel) == 1 and it.ann.rating == rating) else rating
            write_xmp_async(it.path, it.ann)
        self._notify_annotation_changed(sel)
        if self._rating_only_active():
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
            write_xmp_async(it.path, it.ann)
        self._notify_annotation_changed(sel)

    def rotate_selected(self, delta: int) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        if not sel:
            return
        for it in sel:
            it.ann.rotation = (it.ann.rotation + delta) % 360
            write_xmp_async(it.path, it.ann)
            self.thumb_cache.pop(str(it.path), None)
        self.refresh_grid()
        if self.stack.currentIndex() == 1:
            self._load_preview_current()

    def reset_rotation_selected(self) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        for it in sel:
            it.ann.rotation = 0
            write_xmp_async(it.path, it.ann)
            self.thumb_cache.pop(str(it.path), None)
        self.refresh_grid()
        if self.stack.currentIndex() == 1:
            self._load_preview_current()

    def auto_orient_selected(self) -> None:
        targets = [x for x in self.selected_media() if not x.is_video]
        if not targets:
            return
        self._auto_orient_list(targets)

    def auto_orient_folder(self) -> None:
        targets = [x for x in self.items if not x.is_video]
        if targets:
            self._auto_orient_list(targets)

    def _auto_orient_list(self, targets: List[MediaItem]) -> None:
        changed = 0
        for it in targets:
            if not it.meta.exif_orientation:
                it.meta = read_exif_meta_fast(it.path)
            if it.ann.rotation != 0:
                it.ann.rotation = 0
                write_xmp_async(it.path, it.ann)
                self.thumb_cache.pop(str(it.path), None)
                changed += 1
        self.status_msg.setText(tr(f"Автоповорот перевірив {len(targets)} фото (оновлено: {changed})", f"Auto-orient checked {len(targets)} photos (updated: {changed})"))
        if changed:
            self.refresh_grid()
            if self.stack.currentIndex() == 1:
                self._load_preview_current()

    # -----------------------------------------------------------------------
    # Повноекранний перегляд та слайдшоу
    # -----------------------------------------------------------------------

    def toggle_preview(self) -> None:
        self.set_tab(0 if self.stack.currentIndex() == 1 else 1)

    def _on_space(self) -> None:
        if self.slideshow_active:
            self.toggle_slideshow()
        else:
            self.toggle_preview()

    def toggle_fullscreen(self) -> None:
        if self.is_fullscreen:
            self.exit_fullscreen()
        else:
            self.enter_fullscreen()

    def _set_fullscreen_hud_visible(self, visible: bool) -> None:
        self._fullscreen_hud_visible = visible
        self.preview_hud.setVisible(visible)
        self.btn_pv_fs_exit.setVisible(visible and self.is_fullscreen)
        self.btn_pv_fs.setVisible(visible and not self.is_fullscreen)
        self.btn_pv_close.setVisible(visible)
        self.pv_slideshow_badge.setVisible(visible and self.slideshow_active)

    def _toggle_fullscreen_hud(self) -> None:
        if self.is_fullscreen and self.stack.currentIndex() == 1:
            self._hud_hide_timer.stop()
            self._set_fullscreen_hud_visible(not self._fullscreen_hud_visible)

    def _auto_hide_fullscreen_hud(self) -> None:
        if self.is_fullscreen and self._fullscreen_hud_visible and not self._hud_hovering:
            self._set_fullscreen_hud_visible(False)

    def enter_fullscreen(self) -> None:
        if not self.visible:
            return
        if self.stack.currentIndex() != 1:
            self.set_tab(1)
        if not self.is_fullscreen:
            self._saved_panels = (self.sidebar_panel.isVisible(), self.info_scroll.isVisible())
        self.is_fullscreen = True
        self.toolbar_frame.setVisible(False)
        self.sidebar_panel.setVisible(False)
        self.info_scroll.setVisible(False)
        self.status_bar_frame.setVisible(False)
        self.zoom_view.setBackgroundBrush(QColor("#000000"))
        self._set_fullscreen_hud_visible(False)
        self.showFullScreen()
        self._refresh_all_icons()
        self.btn_pv_fs.setToolTip(tr("Вийти з повного екрана (F)", "Exit fullscreen (F)"))
        self.hud_fs_btn.setToolTip(tr("Вийти з повного екрана (F)", "Exit fullscreen (F)"))
        QTimer.singleShot(20, self.zoom_view.fit_to_view)

    def exit_fullscreen(self) -> None:
        self._hud_hide_timer.stop()
        if self.slideshow_active:
            self.stop_slideshow(silent=True)
        self.is_fullscreen = False
        self.showNormal()
        self.toolbar_frame.setVisible(True)
        self.status_bar_frame.setVisible(True)
        self.zoom_view.setBackgroundBrush(QColor("#141414"))
        self._set_fullscreen_hud_visible(True)
        sb_vis, inf_vis = self._saved_panels
        self.sidebar_panel.setVisible(sb_vis)
        self.info_scroll.setVisible(inf_vis)
        self.btn_sidebar.setChecked(sb_vis)
        self.btn_info.setChecked(inf_vis)
        self._refresh_all_icons()
        self.btn_pv_fs.setToolTip(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        self.hud_fs_btn.setToolTip(tr("Повний екран (F / F11)", "Fullscreen (F / F11)"))
        QTimer.singleShot(20, self.zoom_view.fit_to_view)

    def _update_slideshow_ui(self) -> None:
        self.hud_ss_int_btn.setText(f"{self.slideshow_interval_sec}{tr('с', 's')}")
        if self.slideshow_active:
            self.pv_slideshow_badge.setText(f"▶ {tr('Слайдшоу', 'Slideshow')} · {self.slideshow_interval_sec}{tr('с', 's')}")
            self.pv_slideshow_badge.setVisible(not self.is_fullscreen or self._fullscreen_hud_visible)
            self.hud_ss_btn.setToolTip(tr("Зупинити слайдшоу (S)", "Stop slideshow (S)"))
        else:
            self.pv_slideshow_badge.setVisible(False)
            self.hud_ss_btn.setToolTip(tr("Запустити слайдшоу (S)", "Start slideshow (S)"))
        self.btn_slideshow.setIcon(make_icon("pause" if self.slideshow_active else "play", self._accent_hex() if self.slideshow_active else self._fg_hex(), 16))
        self.hud_ss_btn.setIcon(make_icon("pause" if self.slideshow_active else "play", "#f2f3f5", 16))
        self.btn_slideshow.setMenu(self._build_slideshow_menu())
        self.hud_ss_int_btn.setMenu(self._build_slideshow_menu())

    def _set_slideshow_transition(self, key: str) -> None:
        if key in ("fade", "slide", "none"):
            self.slideshow_transition = key
            self.settings.setValue("slideshowTransition", key)
            self._update_slideshow_ui()

    def _set_slideshow_transition_duration(self, sec: float) -> None:
        self.slideshow_transition_duration = max(0.15, min(3.0, float(sec)))
        self.settings.setValue("slideshowTransitionDuration", self.slideshow_transition_duration)
        self._update_slideshow_ui()

    def start_slideshow(self, enter_fullscreen: bool = False) -> None:
        if not self.visible:
            self.status_msg.setText(tr("Немає фото для слайдшоу", "No photos for slideshow"))
            return
        if not self.selected_media():
            self.grid.setCurrentRow(0)
            self.grid.item(0).setSelected(True)
        if enter_fullscreen:
            self.enter_fullscreen()
        elif self.stack.currentIndex() != 1:
            self.set_tab(1)
        self.slideshow_active = True
        self.slideshow_timer.start(self.slideshow_interval_sec * 1000)
        self._update_slideshow_ui()
        self.status_msg.setText(tr(f"Слайдшоу запущено ({self.slideshow_interval_sec} с)", f"Slideshow started ({self.slideshow_interval_sec}s)"))

    def stop_slideshow(self, silent: bool = False) -> None:
        self.slideshow_timer.stop()
        was = self.slideshow_active
        self.slideshow_active = False
        self._update_slideshow_ui()
        if was and not silent:
            self.status_msg.setText(tr("Слайдшоу зупинено", "Slideshow stopped"))

    def toggle_slideshow(self) -> None:
        if self.slideshow_active:
            self.stop_slideshow(silent=False)
        else:
            self.start_slideshow(enter_fullscreen=False)

    def _set_slideshow_interval(self, sec: int) -> None:
        self.slideshow_interval_sec = max(1, min(60, sec))
        self.settings.setValue("slideshowInterval", self.slideshow_interval_sec)
        if self.slideshow_active:
            self.slideshow_timer.start(self.slideshow_interval_sec * 1000)
        self._update_slideshow_ui()

    def _toggle_slideshow_loop(self) -> None:
        self.slideshow_loop = not self.slideshow_loop
        self.settings.setValue("slideshowLoop", self.slideshow_loop)
        self._update_slideshow_ui()

    def _slideshow_tick(self) -> None:
        if not self.visible:
            self.stop_slideshow(silent=True)
            return
        row = self.grid.currentRow()
        if row < 0:
            row = 0
        nxt = -1
        for offset in range(1, len(self.visible) + 1):
            cand = row + offset
            if cand >= len(self.visible):
                if not self.slideshow_loop:
                    self.stop_slideshow(silent=True)
                    self.status_msg.setText(tr("Слайдшоу завершено", "Slideshow finished"))
                    return
                cand = cand % len(self.visible)
            if not self.visible[cand].is_video:
                nxt = cand
                break
        if nxt < 0:
            self.stop_slideshow(silent=True)
            return
        self.grid.blockSignals(True)
        self.grid.clearSelection()
        self.grid.setCurrentRow(nxt)
        self.grid.item(nxt).setSelected(True)
        self.grid.blockSignals(False)
        self._load_preview_current()

    def toggle_zoom_preview(self) -> None:
        if self.stack.currentIndex() != 1:
            return
        if self.zoom_view._zoom > 1.05:
            self.zoom_view.fit_to_view()
        else:
            self.zoom_view.set_zoom(2.5)

    def _on_escape(self) -> None:
        if self.slideshow_active:
            self.stop_slideshow(silent=False)
            return
        if self.is_fullscreen:
            self.exit_fullscreen()
            return
        if self.stack.currentIndex() == 1:
            if self.zoom_view._zoom > 1.05:
                self.zoom_view.fit_to_view()
            else:
                self.set_tab(0)

    def _step_preview(self, delta: int) -> None:
        if not self.visible:
            return
        row = self.grid.currentRow()
        if row < 0:
            row = 0
        nxt = max(0, min(len(self.visible) - 1, row + delta))
        if nxt == row:
            return
        self.grid.blockSignals(True)
        self.grid.clearSelection()
        self.grid.setCurrentRow(nxt)
        self.grid.item(nxt).setSelected(True)
        self.grid.blockSignals(False)
        self._load_preview_current()
        if self.slideshow_active:
            self.slideshow_timer.start(self.slideshow_interval_sec * 1000)

    def _preview_max_side(self) -> int:
        scr = self.screen() or QGuiApplication.primaryScreen()
        if scr is None:
            return 1920
        geo = scr.geometry()
        dpr = max(1.0, float(scr.devicePixelRatio()))
        return min(2200, max(1600, int(round(max(geo.width(), geo.height()) * dpr))))

    def _preview_cache_key(self, it: MediaItem) -> str:
        return f"{it.path}|{it.ann.rotation % 360}"

    def _put_preview_cache(self, key: str, pm: QPixmap) -> None:
        self.preview_cache[key] = pm
        self.preview_cache.move_to_end(key)
        while len(self.preview_cache) > 10:
            self.preview_cache.popitem(last=False)

    def _effective_transition_ms(self) -> int:
        sec = min(self.slideshow_transition_duration, max(0.15, self.slideshow_interval_sec * 0.8))
        return int(round(sec * 1000))

    def _run_pending_prefetch(self) -> None:
        row = self._pending_prefetch_row
        self._pending_prefetch_row = None
        if row is None or self.stack.currentIndex() != 1:
            return
        self._prefetch_previews(row)

    def _prefetch_previews(self, center_row: int) -> None:
        max_side = self._preview_max_side()
        gen = self._folder_gen
        for offset in (1, -1, 2):
            idx = center_row + offset
            if 0 <= idx < len(self.visible):
                it = self.visible[idx]
                if it.is_video:
                    continue
                ckey = self._preview_cache_key(it)
                if ckey not in self.preview_cache and ckey not in self._preview_pending:
                    self._preview_pending.add(ckey)
                    is_stale = lambda g=gen, r=idx: (g != self._folder_gen) or (self.stack.currentIndex() != 1) or (abs(self.grid.currentRow() - r) > 3)
                    self.preview_pool.start(PreviewWorker(it.path, -1, max_side, it.ann.rotation, is_stale, self.preview_signals))

    def _on_preview_loaded(self, path_str: str, req_id: int, qimg: QImage, meta: PhotoMeta) -> None:
        mi = self.item_by_path.get(path_str)
        rot = mi.ann.rotation % 360 if mi else 0
        ckey = f"{path_str}|{rot}"
        self._preview_pending.discard(ckey)
        if qimg.isNull():
            return
        if mi is not None and meta and meta.dimensions:
            mi.meta = meta
        pm = QPixmap.fromImage(qimg)
        self._put_preview_cache(ckey, pm)
        if req_id != self._preview_req_id:
            return
        sel = self.selected_media()
        if not sel or str(sel[0].path) != path_str:
            return
        tr_mode = self.slideshow_transition if self.slideshow_active else "none"
        self.zoom_view.set_transition_duration(self._effective_transition_ms())
        self.zoom_view.set_pixmap(pm, reset=True, transition=tr_mode)
        self._update_hud_info(sel[0])
        if self.info_scroll.isVisible():
            self._populate_inspector_meta(sel[0])

    def _load_preview_current(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        it = sel[0]
        if it.is_video:
            if os.name == "nt":
                os.startfile(str(it.path))
            self.set_tab(0)
            return
        self._preview_req_id += 1
        req_id = self._preview_req_id
        ckey = self._preview_cache_key(it)
        tr_mode = self.slideshow_transition if self.slideshow_active else "none"
        self.zoom_view.set_transition_duration(self._effective_transition_ms())
        if ckey in self.preview_cache:
            pm = self.preview_cache[ckey]
            self.preview_cache.move_to_end(ckey)
            self.zoom_view.set_pixmap(pm, reset=True, transition=tr_mode)
        else:
            if not self.slideshow_active:
                thumb_pm = self.thumb_cache.get(str(it.path))
                if thumb_pm is not None and not thumb_pm.isNull():
                    self.zoom_view.set_pixmap(thumb_pm, reset=True, transition="none")
            self._preview_pending.add(ckey)
            gen = self._folder_gen
            is_stale = lambda g=gen, rid=req_id: (g != self._folder_gen) or (rid != self._preview_req_id)
            self.preview_pool.start(PreviewWorker(it.path, req_id, self._preview_max_side(), it.ann.rotation, is_stale, self.preview_signals))
        self._update_status_bar()
        self._update_hud_info(it)
        if self.info_scroll.isVisible():
            self._populate_inspector_meta(it)
        row = self.grid.currentRow()
        if row >= 0:
            self._pending_prefetch_row = row
            self._prefetch_timer.start()

    def _on_zoom_changed(self, z: float) -> None:
        self.hud_zoom_btn.setText(f"{int(round(z * 100))}%" if z > 1.03 else tr("Вмістити", "Fit"))

    # -----------------------------------------------------------------------
    # Контекстні меню, редактори, поділитися, метадані
    # -----------------------------------------------------------------------

    def _show_grid_context_menu(self, pos: QPoint) -> None:
        self._show_context_menu(self.grid.mapToGlobal(pos))

    def _show_preview_context_menu(self, pos: QPoint) -> None:
        self._show_context_menu(self.zoom_view.mapToGlobal(pos))

    def _show_context_menu(self, global_pos: QPoint) -> None:
        sel = self.selected_media()
        if not sel:
            return
        menu = QMenu(self)
        tagged = self._tagged_items()
        if tagged:
            menu.addAction(tr(f"Вибрати всі позначені ({len(tagged)})", f"Select All Tagged ({len(tagged)})"), self.select_tagged)
            menu.addAction(tr(f"Копіювати позначені в папку… ({len(tagged)})", f"Copy Tagged to Folder… ({len(tagged)})"), lambda: self.transfer_dialog(move=False, tagged_only=True))
            menu.addAction(tr(f"Перемістити позначені в папку… ({len(tagged)})", f"Move Tagged to Folder… ({len(tagged)})"), lambda: self.transfer_dialog(move=True, tagged_only=True))
            menu.addSeparator()
        m_rate = menu.addMenu(tr("Вибрати за рейтингом", "Select by Rating"))
        m_rate.addAction(tr(f"Усі з зірочками ({len(self._rated_items())})", f"All Rated ({len(self._rated_items())})"), lambda: self.show_only_rating(None))
        for r in range(5, 0, -1):
            cnt = len(self._rated_items(exact=r))
            m_rate.addAction(f"{'★' * r} ({cnt})", lambda rating=r: self.show_only_rating(rating))
        if self._rating_only_active():
            m_rate.addSeparator()
            m_rate.addAction(tr("Показати всі файли", "Show All Files"), self.reset_filters)
        menu.addSeparator()
        menu.addAction(tr("Перегляд на повний екран (F)", "Fullscreen Preview (F)"), self.enter_fullscreen)
        menu.addAction(tr("Запустити слайдшоу (S)", "Start Slideshow (S)"), lambda: self.start_slideshow(enter_fullscreen=True))
        menu.addSeparator()
        menu.addAction(tr("Копіювати у буфер (Ctrl+C)", "Copy to Clipboard (Ctrl+C)"), self.copy_selected_to_clipboard)
        menu.addAction(tr("Копіювати вибрані в папку…", "Copy Selected to Folder…"), lambda: self.transfer_dialog(move=False, tagged_only=False))
        menu.addAction(tr("Перемістити вибрані в папку…", "Move Selected to Folder…"), lambda: self.transfer_dialog(move=True, tagged_only=False))
        menu.addAction(tr("Нова папка з вибраних…", "New Folder from Selected…"), lambda: self.new_folder_from_selection(tagged_only=False))
        menu.addAction(tr("Експортувати фото…", "Export Photos…"), self.open_export_dialog)
        menu.addSeparator()
        m_label = menu.addMenu(tr("Кольорова мітка", "Color Label"))
        for key, _, _ in COLOR_LABELS:
            m_label.addAction(label_title(key), lambda k=key: self.set_label_selected(k))
        menu.addAction(tr("Повернути ліворуч 90° ([)", "Rotate Left 90° ([)"), lambda: self.rotate_selected(-90))
        menu.addAction(tr("Повернути праворуч 90° (])", "Rotate Right 90° (])"), lambda: self.rotate_selected(90))
        menu.addAction(tr("Позначити / зняти позначку (T)", "Tag / Untag (T)"), self.toggle_tag_selected)
        menu.addAction(tr("Метадані IPTC…", "IPTC Metadata…"), self.open_metadata_dialog)
        menu.addSeparator()
        menu.addAction(tr("Показати у Провіднику", "Show in Explorer"), self.reveal_in_explorer)
        menu.addAction(tr("Перемістити у Кошик", "Move to Trash"), self.trash_selected)
        menu.exec(global_pos)

    def copy_selected_to_clipboard(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        mime = QMimeData()
        mime.setUrls([QUrl.fromLocalFile(str(it.path)) for it in sel])
        QApplication.clipboard().setMimeData(mime)
        self.status_msg.setText(tr(f"Скопійовано у буфер обміну: {len(sel)}", f"Copied to clipboard: {len(sel)}"))

    def _copy_selected_paths(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        QApplication.clipboard().setText("\n".join(str(it.path) for it in sel))
        self.status_msg.setText(tr(f"Шлях скопійовано: {len(sel)}", f"Path copied: {len(sel)}"))

    def _share_selected_quick(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        self.copy_selected_to_clipboard()
        QMessageBox.information(
            self,
            tr("Швидке надсилання", "Quick Share"),
            tr(
                f"Файли ({len(sel)}) скопійовано в буфер обміну!\n"
                "Тепер просто натисніть Ctrl+V у Telegram, Viber, WhatsApp або пошті.",
                f"Copied {len(sel)} file(s) to the clipboard!\n"
                "Press Ctrl+V in Telegram, Viber, WhatsApp, or email.",
            ),
        )

    def _open_in_editor(self, exe_path: str) -> None:
        sel = self.selected_media()
        if not sel:
            return
        try:
            subprocess.Popen([exe_path, *[str(x.path) for x in sel]])
        except Exception as e:
            QMessageBox.warning(self, tr("Редактор", "Editor"), tr(f"Не вдалося відкрити редактор:\n{e}", f"Failed to open editor:\n{e}"))

    def _choose_and_open_editor(self) -> None:
        exe, _ = QFileDialog.getOpenFileName(self, tr("Виберіть програму-редактор", "Select editor application"), r"C:\Program Files", tr("Програми (*.exe)", "Programs (*.exe)"))
        if exe:
            self._open_in_editor(exe)

    def open_metadata_dialog(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        dlg = MetadataDialog(sel, self)
        if dlg.exec() == QDialog.DialogCode.Accepted:
            dlg.apply_to_targets()
            self._on_selection_changed()

    def open_certificate_dialog(self) -> None:
        CertificateDialog(self).exec()

    def open_ingest_dialog(self) -> None:
        dlg = IngestDialog(self)
        if dlg.exec() != QDialog.DialogCode.Accepted:
            return
        src_s = dlg.src_edit.text().strip()
        dst_s = dlg.dst_edit.text().strip()
        if not src_s or not os.path.isdir(src_s):
            QMessageBox.warning(self, tr("Імпорт", "Import"), tr("Оберіть коректну папку-джерело.", "Choose a valid source folder."))
            return
        if not dst_s:
            QMessageBox.warning(self, tr("Імпорт", "Import"), tr("Оберіть основну папку призначення.", "Choose a primary destination folder."))
            return
        src = Path(src_s)
        dst = Path(dst_s)
        bak = Path(dlg.bak_edit.text().strip()) if dlg.bak_edit.text().strip() else None
        by_date = dlg.by_date_cb.isChecked()
        skip_dup = dlg.skip_dup_cb.isChecked()

        plan: List[Tuple[Path, Path, bool]] = []
        for f in src.rglob("*"):
            if not f.is_file() or f.suffix.lower() not in ALL_MEDIA_EXTS:
                continue
            sub = datetime.fromtimestamp(f.stat().st_mtime).strftime("%Y-%m-%d") if by_date else ""
            target = (dst / sub / f.name) if sub else (dst / f.name)
            if skip_dup and target.exists():
                continue
            plan.append((f, target, False))
            if bak is not None:
                btarget = (bak / sub / f.name) if sub else (bak / f.name)
                if not (skip_dup and btarget.exists()):
                    plan.append((f, btarget, False))
        if not plan:
            QMessageBox.information(self, tr("Імпорт", "Import"), tr("Нових файлів для імпорту не знайдено.", "No new files found to import."))
            return
        self.busy = True
        self.progress_bar.setRange(0, len(plan))
        self.progress_bar.setValue(0)
        self.progress_bar.setVisible(True)
        self.progress_pct.setText("0%")
        self.progress_pct.setVisible(True)
        self.io_pool.start(TransferWorker(plan, False, tr("Імпорт", "Import"), dst.name, self.transfer_signals))

    # -----------------------------------------------------------------------
    # Копіювання, переміщення, нова папка, експорт, Кошик
    # -----------------------------------------------------------------------

    def _on_files_dropped(self, paths: List[str], dest_dir: str, move: bool) -> None:
        self._run_transfer([Path(p) for p in paths], Path(dest_dir), move=move)

    def _prompt_new_folder(self, parent_dir: Path) -> Optional[Path]:
        name, ok = QInputDialog.getText(self, tr("Нова папка", "New Folder"), tr(f"Створити папку в «{parent_dir.name}»:", f"Create folder in “{parent_dir.name}”:"))
        if not ok or not name.strip():
            return None
        target = parent_dir / name.strip()
        try:
            target.mkdir(parents=True, exist_ok=True)
            self._populate_sidebar()
            return target
        except Exception as e:
            QMessageBox.warning(self, tr("Помилка", "Error"), tr(f"Не вдалося створити папку:\n{e}", f"Could not create folder:\n{e}"))
            return None

    def new_folder_from_selection(self, tagged_only: bool = False) -> None:
        items = self._tagged_items() if tagged_only else self.selected_media()
        if not items or not self.current_folder:
            return
        dest = self._prompt_new_folder(self.current_folder)
        if dest:
            self._run_transfer([x.path for x in items], dest, move=False)

    def transfer_dialog(self, move: bool, tagged_only: bool = False) -> None:
        targets = self._tagged_items() if tagged_only else self.selected_media()
        if not targets:
            return
        title = tr("Перемістити у папку", "Move to Folder") if move else tr("Копіювати у папку", "Copy to Folder")
        dest = QFileDialog.getExistingDirectory(self, title)
        if dest:
            self._run_transfer([x.path for x in targets], Path(dest), move=move)

    def _run_transfer(self, sources: List[Path], dest: Path, move: bool) -> None:
        if self.busy:
            QMessageBox.information(self, tr("Зачекайте", "Please Wait"), tr("Попередня операція ще виконується.", "The previous operation is still running."))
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
        verb = tr("Переміщення", "Moving") if move else tr("Копіювання", "Copying")
        self.io_pool.start(TransferWorker(plan, move, verb, dest.name, self.transfer_signals))

    def _run_embedded_export(self) -> None:
        mode = self.conv_src_combo.currentIndex()
        if mode == 0:
            src_items = [x for x in self.selected_media() if not x.is_video]
        elif mode == 1:
            src_items = [x for x in self._tagged_items() if not x.is_video]
        else:
            src_items = [x for x in self.visible if not x.is_video]
        if not src_items:
            QMessageBox.information(self, tr("Експорт", "Export"), tr("Немає фото для експорту.", "No photos to export."))
            return
        dest = QFileDialog.getExistingDirectory(self, tr("Оберіть папку для збереження експорту", "Choose destination folder for export"))
        if not dest:
            return
        sz_txt = self.conv_size_combo.currentText()
        max_px = None if self.conv_size_combo.currentIndex() == 0 else int(sz_txt.split()[0])
        self._start_export(src_items, Path(dest), self.conv_fmt_combo.currentText(), max_px, self.conv_quality_spin.value())

    def open_export_dialog(self) -> None:
        sel = [x for x in self.selected_media() if not x.is_video]
        if not sel:
            sel = [x for x in self.visible if not x.is_video]
        if not sel:
            QMessageBox.information(self, tr("Експорт", "Export"), tr("Немає фото для експорту.", "No photos to export."))
            return
        dlg = ExportDialog(len(sel), self)
        if dlg.exec() != QDialog.DialogCode.Accepted:
            return
        dest = QFileDialog.getExistingDirectory(self, tr("Оберіть папку для збереження експорту", "Choose destination folder for export"))
        if not dest:
            return
        self._start_export(sel, Path(dest), dlg.fmt_combo.currentText(), dlg.selected_max_px(), dlg.quality_spin.value())

    def _start_export(self, items: List[MediaItem], dest: Path, fmt: str, max_px: Optional[int], quality: int) -> None:
        self.busy = True
        self.progress_bar.setRange(0, len(items))
        self.progress_bar.setValue(0)
        self.progress_bar.setVisible(True)
        self.progress_pct.setText("0%")
        self.progress_pct.setVisible(True)
        self.io_pool.start(ExportWorker(items, dest, fmt, max_px, quality, self.transfer_signals))

    def _on_op_progress(self, done: int, total: int, verb: str) -> None:
        self.progress_bar.setValue(done)
        pct = int(round((done / max(1, total)) * 100))
        self.progress_pct.setText(f"{pct}%")
        self.status_msg.setText(tr(f"{verb}: {pct}% ({done} з {total})", f"{verb}: {pct}% ({done} of {total})"))

    def _on_op_finished(self, ok: int, failed: int, total: int, dest_name: str) -> None:
        self.busy = False
        self.progress_bar.setVisible(False)
        self.progress_pct.setVisible(False)
        self.status_msg.setText(tr(f"Готово: {ok} з {total} → {dest_name}", f"Done: {ok} of {total} → {dest_name}") + (tr(f" (помилок: {failed})", f" (failed: {failed})") if failed else ""))
        if self.current_folder:
            self.open_folder(self.current_folder)

    def _reveal_path(self, path: Path) -> None:
        p = str(path)
        if os.name == "nt":
            if path.is_dir():
                subprocess.Popen(["explorer", p])
            else:
                subprocess.Popen(["explorer", f"/select,{p}"])
        elif sys.platform == "darwin":
            subprocess.Popen(["open", "-R", p])

    def reveal_in_explorer(self) -> None:
        sel = self.selected_media()
        if sel:
            self._reveal_path(sel[0].path)
        elif self.current_folder:
            self._reveal_path(self.current_folder)

    def trash_selected(self) -> None:
        sel = self.selected_media()
        if not sel:
            return
        reply = QMessageBox.question(self, tr("У Кошик", "Move to Trash"), tr(f"Перемістити {len(sel)} файлів у Кошик?", f"Move {len(sel)} file(s) to Trash?"))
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
