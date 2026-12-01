#!/usr/bin/env python3
"""アートワーク SVG (1024x1024, 全面塗り) を iOS / macOS アイコンの PNG に書き出す。

使い方:
  render.py ARTWORK.svg OUTDIR [--target ios|macos|both]

出力 (OUTDIR 配下):
  ios-1024.png       App Store / Xcode に渡す正方形・不透明の本番画像 (角丸はシステムが掛ける)
  ios-preview.png    角丸マスクを掛けた確認用
  macos-1024.png     824px の角丸形状 + 影を 1024 キャンバスに置いた本番画像 (.icns の元)
  sheet.png          明暗の壁紙に小サイズで並べた確認用シート

SVG の描画にはヘッドレス Chrome を使う。ImageMagick 内蔵の MSVG はフィルタや
グラデーションの再現が不完全で、仕上がりの確認に使えないため。
"""
import argparse
import base64
import math
import mimetypes
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CANVAS = 1024
# macOS (Big Sur 以降) のアイコングリッド: 1024 キャンバスに 824 の形状、上下左右 100 の余白
MAC_SHAPE = 824
MAC_INSET = (CANVAS - MAC_SHAPE) // 2


def squircle_path(x: float, y: float, size: float, n: float = 5.0, steps: int = 720) -> str:
    """Apple の continuous corner に近い超楕円 |x|^n + |y|^n = 1 のパス。"""
    r = size / 2
    cx, cy = x + r, y + r
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        px = cx + r * math.copysign(abs(c) ** (2 / n), c)
        py = cy + r * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{px:.2f},{py:.2f}")
    return "M" + " L".join(pts) + " Z"


def inline_local_refs(svg: str, base: Path) -> str:
    """href が指すローカルファイルを data URI に置き換える。

    SVG を <image> として読み込むと外部リソースは読まれないため、ここで埋め込む。
    """

    def repl(m: re.Match) -> str:
        attr, quote, ref = m.group(1), m.group(2), m.group(3)
        if ref.startswith(("data:", "#", "http:", "https:")):
            return m.group(0)
        path = (base / ref.removeprefix("file://")).resolve()
        if not path.is_file():
            sys.exit(f"参照先が見つからない: {ref}")
        mime = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
        data = base64.b64encode(path.read_bytes()).decode()
        return f"{attr}={quote}data:{mime};base64,{data}{quote}"

    return re.sub(r'((?:xlink:)?href)=(["\'])(.*?)\2', repl, svg)


def screenshot(html: str, out: Path, width: int = CANVAS, height: int = CANVAS) -> None:
    with tempfile.TemporaryDirectory() as td:
        page = Path(td) / "page.html"
        page.write_text(html)
        subprocess.run(
            [
                CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                "--force-device-scale-factor=1", "--default-background-color=00000000",
                f"--window-size={width},{height}", f"--screenshot={out}", page.as_uri(),
            ],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )


def page(body: str) -> str:
    return (
        "<!doctype html><html><head><style>html,body{margin:0;background:transparent}"
        "svg{display:block}</style></head><body>" + body + "</body></html>"
    )


def art_image(uri: str, x: float, y: float, size: float, clip: str = "") -> str:
    attr = f' clip-path="url(#{clip})"' if clip else ""
    return f'<image href="{uri}" x="{x}" y="{y}" width="{size}" height="{size}"{attr} preserveAspectRatio="none"/>'


def render_ios(uri: str, outdir: Path) -> None:
    full = f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}">{art_image(uri, 0, 0, CANVAS)}</svg>'
    raw = outdir / "ios-1024.png"
    screenshot(page(full), raw)
    # iOS の本番画像は透過不可。万一透過部分があれば白で埋める
    subprocess.run(["magick", raw, "-background", "white", "-alpha", "remove", "-alpha", "off", raw], check=True)

    clip = f'<defs><clipPath id="sq"><path d="{squircle_path(0, 0, CANVAS)}"/></clipPath></defs>'
    masked = f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}">{clip}{art_image(uri, 0, 0, CANVAS, "sq")}</svg>'
    screenshot(page(masked), outdir / "ios-preview.png")


def render_macos(uri: str, outdir: Path) -> None:
    d = squircle_path(MAC_INSET, MAC_INSET, MAC_SHAPE)
    defs = (
        f'<defs><clipPath id="sq"><path d="{d}"/></clipPath>'
        '<filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">'
        '<feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000" flood-opacity="0.3"/>'
        "</filter></defs>"
    )
    body = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}">{defs}'
        f'<path d="{d}" fill="#000" filter="url(#shadow)"/>'
        f"{art_image(uri, MAC_INSET, MAC_INSET, MAC_SHAPE, 'sq')}</svg>"
    )
    screenshot(page(body), outdir / "macos-1024.png")


def contact_sheet(outdir: Path, targets: list[str]) -> None:
    """ホーム画面相当の小サイズで、明るい壁紙と暗い壁紙の両方に並べる。"""
    sources = []
    if "ios" in targets:
        sources.append(outdir / "ios-preview.png")
    if "macos" in targets:
        sources.append(outdir / "macos-1024.png")
    sizes = [180, 120, 60, 32]
    cells = []
    for bg in ("#e9edf2", "#1c1c1e"):
        for src in sources:
            for s in sizes:
                cells.append(f'<div style="background:{bg};width:200px;height:200px;display:flex;align-items:center;justify-content:center">'
                             f'<img src="{src.resolve().as_uri()}" width="{s}" height="{s}"></div>')
    cols = len(sizes)
    rows = len(cells) // cols
    html = page(f'<div style="display:grid;grid-template-columns:repeat({cols},200px)">{"".join(cells)}</div>')
    screenshot(html, outdir / "sheet.png", width=200 * cols, height=200 * rows)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("artwork", type=Path)
    ap.add_argument("outdir", type=Path)
    ap.add_argument("--target", choices=["ios", "macos", "both"], default="both")
    args = ap.parse_args()

    if not Path(CHROME).exists():
        sys.exit(f"Chrome が見つからない: {CHROME}")
    if not shutil.which("magick"):
        sys.exit("ImageMagick (magick) が見つからない")

    svg = inline_local_refs(args.artwork.read_text(), args.artwork.parent)
    uri = "data:image/svg+xml;base64," + base64.b64encode(svg.encode()).decode()
    args.outdir.mkdir(parents=True, exist_ok=True)

    targets = ["ios", "macos"] if args.target == "both" else [args.target]
    if "ios" in targets:
        render_ios(uri, args.outdir)
    if "macos" in targets:
        render_macos(uri, args.outdir)
    contact_sheet(args.outdir, targets)
    for p in sorted(args.outdir.glob("*.png")):
        print(p)


if __name__ == "__main__":
    main()
