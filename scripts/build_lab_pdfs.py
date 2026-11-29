#!/usr/bin/env python3
"""Génère un PDF par atelier à partir de labs/NN-*/README.md.

Usage :
    python scripts/build_lab_pdfs.py            # régénère les ateliers modifiés
    python scripts/build_lab_pdfs.py --all      # régénère tous les ateliers
    python scripts/build_lab_pdfs.py --watch    # surveille labs/ et régénère à chaque changement
    python scripts/build_lab_pdfs.py 03 07      # ne traite que les ateliers 03 et 07

Sortie : pdf/ateliers/Atelier-NN-<nom>.pdf
Un ateliers est considéré "modifié" si l'empreinte (SHA-256) de son README.md
ou de ses images a changé depuis la dernière génération (pdf/ateliers/.hashes.json).

Dépendances : Python 3.9+, markdown, pymdown-extensions, pygments (déjà requis par MkDocs)
et un navigateur Chromium (Microsoft Edge ou Google Chrome) pour l'impression PDF.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import html
import json
import mimetypes
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata
from pathlib import Path

import markdown
from pygments.formatters import HtmlFormatter

ROOT = Path(__file__).resolve().parent.parent
LABS = ROOT / "labs"
OUT = ROOT / "pdf" / "ateliers"
HASHES = OUT / ".hashes.json"
IMG_EXT = {".png", ".jpg", ".jpeg", ".gif", ".svg", ".webp"}

BROWSER_CANDIDATES = [
    os.environ.get("PDF_BROWSER", ""),
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
]
for name in ("msedge", "google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"):
    found = shutil.which(name)
    if found:
        BROWSER_CANDIDATES.append(found)

CSS = """
@page { size: A4; margin: 18mm 15mm 20mm 15mm;
  @bottom-center { content: "Dr. Rym REGAIEG"; font: 8pt 'Segoe UI', Arial, sans-serif; color: #888; }
}
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { font-family: 'Segoe UI', Roboto, Arial, sans-serif; font-size: 10pt; line-height: 1.5; color: #1f2328; }
.cover { border-bottom: 3px solid #326ce5; margin-bottom: 18px; padding-bottom: 8px; }
.cover .meta { color: #666; font-size: 8.5pt; }
h1 { font-size: 19pt; color: #326ce5; margin: 0 0 6px; line-height: 1.25; }
h2 { font-size: 14pt; color: #1d4fb8; border-bottom: 1px solid #d0d7de; padding-bottom: 3px; margin-top: 22px; break-after: avoid; }
h3 { font-size: 12pt; color: #24292f; margin-top: 16px; break-after: avoid; }
h4, h5 { font-size: 10.5pt; break-after: avoid; }
a { color: #0969da; text-decoration: none; }
hr { border: 0; border-top: 1px solid #d0d7de; margin: 16px 0; }
code { font-family: Consolas, 'Cascadia Mono', 'Courier New', monospace; font-size: 8.8pt;
  background: #f0f2f5; padding: 1px 4px; border-radius: 3px; }
pre { background: #f6f8fa; border: 1px solid #d0d7de; border-radius: 5px; padding: 8px 10px;
  white-space: pre-wrap; word-break: break-word; break-inside: avoid; }
pre code { background: none; padding: 0; font-size: 8.5pt; }
.highlight { break-inside: avoid; }
table { border-collapse: collapse; width: 100%; margin: 10px 0; font-size: 9pt; break-inside: avoid; }
th, td { border: 1px solid #d0d7de; padding: 4px 7px; vertical-align: top; text-align: left; }
th { background: #eaf0fc; }
tr:nth-child(even) td { background: #fafbfc; }
img { max-width: 100%; height: auto; display: block; margin: 8px auto; border: 1px solid #e1e4e8; }
blockquote { border-left: 4px solid #d0d7de; margin: 8px 0; padding: 2px 12px; color: #57606a; }
.admonition, details { border-left: 4px solid #448aff; background: #f1f6ff; border-radius: 4px;
  padding: 6px 12px; margin: 12px 0; break-inside: avoid; }
.admonition-title, details summary { font-weight: 600; margin: 0 0 4px; }
.admonition.tip, .admonition.success, details.tip, details.success { border-color: #00bfa5; background: #ecfbf8; }
.admonition.warning, .admonition.caution, details.warning { border-color: #ff9100; background: #fff6ea; }
.admonition.danger, .admonition.failure, .admonition.bug, details.danger { border-color: #ff1744; background: #ffeef0; }
.admonition.question, details.question { border-color: #64dd17; background: #f2fce9; }
.admonition.example, details.example { border-color: #7c4dff; background: #f4f0ff; }
.admonition.info, .admonition.abstract, details.info { border-color: #00b8d4; background: #e9f9fc; }
.mermaid { text-align: center; break-inside: avoid; background: none; border: 0; }
.task-list-item { list-style: none; }
.headerlink { display: none; }
"""

PAGE = """<!doctype html>
<html lang="fr"><head><meta charset="utf-8"><title>%(title)s</title>
<style>%(css)s</style><style>%(pygments)s</style>
</head><body>
<div class="cover"><div class="meta">Formation Kubernetes : orchestration des conteneurs · Fil rouge <em>Campus Summer Portal</em></div></div>
%(body)s
%(mermaid)s
</body></html>
"""

MERMAID_JS = """<script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.min.js"></script>
<script>mermaid.initialize({startOnLoad: true, theme: 'default', securityLevel: 'loose'});</script>"""


def find_browser() -> str:
    for c in BROWSER_CANDIDATES:
        if c and Path(c).exists():
            return c
    sys.exit("Aucun navigateur Chromium trouvé (Edge/Chrome). Définissez PDF_BROWSER=<chemin>.")


def lab_dirs(filters: list[str]) -> list[Path]:
    dirs = sorted(d for d in LABS.iterdir() if d.is_dir() and re.match(r"\d\d", d.name) and (d / "README.md").exists())
    if filters:
        dirs = [d for d in dirs if any(d.name.startswith(f.zfill(2)) for f in filters)]
    return dirs


def slug(text: str) -> str:
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^A-Za-z0-9]+", "-", text).strip("-")


def pdf_name(lab: Path) -> str:
    num, _, rest = lab.name.partition("-")
    return f"Atelier-{num}-{slug(rest)}.pdf"


def lab_hash(lab: Path) -> str:
    h = hashlib.sha256()
    h.update((ROOT / "scripts" / "build_lab_pdfs.py").read_bytes())  # le gabarit change → tout est régénéré
    files = [lab / "README.md"] + sorted(p for p in lab.rglob("*") if p.suffix.lower() in IMG_EXT)
    for f in files:
        h.update(f.relative_to(lab).as_posix().encode())
        h.update(f.read_bytes())
    return h.hexdigest()


def embed_images(body: str, lab: Path) -> str:
    def repl(m: re.Match) -> str:
        src = html.unescape(m.group(2))
        if re.match(r"^(https?:|data:)", src):
            return m.group(0)
        p = (lab / src.split("#")[0].split("?")[0]).resolve()
        if not p.exists():
            print(f"  ! image introuvable : {src}")
            return m.group(0)
        mime = mimetypes.guess_type(p.name)[0] or "image/png"
        data = base64.b64encode(p.read_bytes()).decode()
        return f'{m.group(1)}data:{mime};base64,{data}{m.group(3)}'

    return re.sub(r'(<img[^>]*?\ssrc=")([^"]+)(")', repl, body)


def fix_links(body: str) -> str:
    """Liens relatifs vers d'autres fichiers du dépôt : sans objet dans un PDF → texte simple."""
    return re.sub(r'<a href="(?!https?:|mailto:|#)[^"]*"', "<a", body)


def render_html(lab: Path) -> str:
    text = (lab / "README.md").read_text(encoding="utf-8")
    md = markdown.Markdown(
        extensions=[
            "admonition", "attr_list", "def_list", "tables", "md_in_html", "toc", "sane_lists",
            "pymdownx.details", "pymdownx.superfences", "pymdownx.highlight", "pymdownx.inlinehilite",
            "pymdownx.tabbed", "pymdownx.tasklist",
        ],
        extension_configs={
            "pymdownx.superfences": {"custom_fences": [
                {"name": "mermaid", "class": "mermaid", "format": __import__("pymdownx.superfences", fromlist=["x"]).fence_div_format}
            ]},
            "pymdownx.highlight": {"use_pygments": True, "guess_lang": False},
            "pymdownx.tabbed": {"alternate_style": False},
        },
    )
    body = md.convert(text)
    body = embed_images(body, lab)
    body = fix_links(body)
    m = re.search(r"^#\s+(.+)$", text, re.M)
    title = m.group(1).strip() if m else lab.name
    return PAGE % {
        "title": html.escape(title),
        "css": CSS,
        "pygments": HtmlFormatter(style="default").get_style_defs(".highlight"),
        "body": body,
        "mermaid": MERMAID_JS if 'class="mermaid"' in body else "",
    }


def print_pdf(browser: str, html_file: Path, pdf_file: Path, wait_js: bool) -> None:
    pdf_file.parent.mkdir(parents=True, exist_ok=True)
    tmp_pdf = pdf_file.with_suffix(".tmp.pdf")
    with tempfile.TemporaryDirectory() as profile:
        cmd = [
            browser, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
            f"--user-data-dir={profile}", "--no-pdf-header-footer", "--print-to-pdf-no-header",
            f"--print-to-pdf={tmp_pdf}", html_file.as_uri(),
        ]
        if wait_js:
            cmd.insert(-1, "--virtual-time-budget=15000")
        subprocess.run(cmd, check=True, capture_output=True, timeout=180)
    if not tmp_pdf.exists() or tmp_pdf.stat().st_size == 0:
        raise RuntimeError(f"Échec de l'impression PDF pour {html_file}")
    tmp_pdf.replace(pdf_file)


def build(filters: list[str], force: bool, browser: str) -> list[Path]:
    hashes = json.loads(HASHES.read_text(encoding="utf-8")) if HASHES.exists() else {}
    built: list[Path] = []
    for lab in lab_dirs(filters):
        out = OUT / pdf_name(lab)
        h = lab_hash(lab)
        if not force and hashes.get(lab.name) == h and out.exists():
            continue
        print(f"→ {lab.name}  ⇒  {out.relative_to(ROOT).as_posix()}")
        page = render_html(lab)
        with tempfile.TemporaryDirectory() as tmp:
            html_file = Path(tmp) / "atelier.html"
            html_file.write_text(page, encoding="utf-8")
            print_pdf(browser, html_file, out, wait_js="mermaid.initialize" in page)
        hashes[lab.name] = h
        built.append(out)
    OUT.mkdir(parents=True, exist_ok=True)
    HASHES.write_text(json.dumps(hashes, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if not built:
        print("Aucun atelier modifié : PDF à jour.")
    return built


def watch(filters: list[str], browser: str, interval: float = 2.0) -> None:
    print(f"Surveillance de {LABS.relative_to(ROOT)}/ (Ctrl+C pour arrêter)…")
    build(filters, False, browser)
    def snapshot() -> dict:
        return {p: p.stat().st_mtime for lab in lab_dirs(filters) for p in [lab / "README.md", *lab.rglob("*")]
                if p.is_file() and (p.name == "README.md" or p.suffix.lower() in IMG_EXT)}
    last = snapshot()
    try:
        while True:
            time.sleep(interval)
            cur = snapshot()
            if cur != last:
                last = cur
                try:
                    build(filters, False, browser)
                except Exception as e:  # on continue à surveiller
                    print(f"  ! {e}")
    except KeyboardInterrupt:
        print("\nArrêt de la surveillance.")


def main() -> None:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("labs", nargs="*", help="numéros d'ateliers à traiter (ex. 01 07)")
    ap.add_argument("--all", action="store_true", help="régénère même si rien n'a changé")
    ap.add_argument("--watch", action="store_true", help="régénère automatiquement à chaque modification")
    args = ap.parse_args()
    browser = find_browser()
    if args.watch:
        watch(args.labs, browser)
    else:
        build(args.labs, args.all, browser)


if __name__ == "__main__":
    main()
