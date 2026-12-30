#!/usr/bin/env python3
"""Package native captures with opaque JPEG copies and a local image gallery."""
from pathlib import Path
import html
import json
import struct
import subprocess
import sys
import zipfile

root = Path(sys.argv[1] if len(sys.argv) > 1 else "build/app-store-screenshots").resolve()
labels = {"today": "Today", "explanation": "Why your load changes", "workout": "Workout in progress", "form": "Form guide", "progress": "Strength progress", "chat": "Ask BodVod", "character": "Character", "recovery": "Recovery", "history": "Workout history", "themes": "Theme picker", "midnight": "Midnight", "daylight": "Daylight", "match_phone": "Match iPhone", "awakened": "Awakened", "warbound": "Warbound", "golden_aura": "Golden Aura", "dusk_runner": "Dusk Runner", "neon_district": "Neon District", "blossom": "Blossom", "tidewater": "Tidewater", "monolith": "Monolith", "parchment": "Parchment", "eclipse": "Eclipse", "tip-jar": "Tip jar — IAP review", "custom-tip": "Custom tip"}
manifest = []
sections = []
for folder, heading in (("raw", "Feature screens"), ("themes", "Theme variations"), ("review", "In-app purchase review")):
    cards = []
    for source in sorted((root / folder).glob("*.png")):
        data = source.read_bytes()
        if data[:8] != b"\x89PNG\r\n\x1a\n":
            raise ValueError(f"Not a PNG: {source}")
        width, height = struct.unpack(">II", data[16:24])
        if (width, height) != (1206, 2622):
            raise ValueError(f"Unexpected screenshot size: {source}: {width} x {height}")
        stem = source.stem
        key = stem[3:] if stem[:2].isdigit() and stem[2:3] == "-" else stem
        title = labels.get(key, key.replace("_", " ").title())
        destination = root / "upload-ready" / folder / (source.stem + ".jpg")
        destination.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "100", str(source), "--out", str(destination)], check=True, stdout=subprocess.DEVNULL)
        original = source.relative_to(root).as_posix()
        upload = destination.relative_to(root).as_posix()
        manifest.append({"title": title, "original": original, "upload": upload, "width": width, "height": height})
        cards.append(f'<figure><a href="{original}"><img src="{upload}" width="1206" height="2622" loading="lazy" alt="{html.escape(title)}"></a><figcaption><strong>{html.escape(title)}</strong><span>1206 × 2622</span><a href="{upload}" download>Upload JPEG</a> · <a href="{original}" download>Original PNG</a></figcaption></figure>')
    if cards:
        sections.append(f'<section><h2>{heading}</h2><div class="grid">{"".join(cards)}</div></section>')
style = "body{margin:0;background:#0b0e14;color:#eef3fb;font:16px system-ui,sans-serif}main{max-width:1400px;margin:auto;padding:48px 28px}h1{font-size:42px;margin:0 0 12px}p{color:#9faec0;line-height:1.6}h2{margin:44px 0 20px}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));gap:22px}figure{margin:0;background:#141a24;border:1px solid #26303f;border-radius:16px;overflow:hidden}img{display:block;width:100%;height:auto}figcaption{padding:16px;line-height:1.8}strong,span{display:block}span{font-size:13px;color:#9faec0}a{color:#8abafa;text-decoration:none}figure>a{display:block}a:hover{text-decoration:underline}"
page = f'<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>BodVod screenshots</title><style>{style}</style><main><h1>BodVod screenshots</h1><p>Real iPhone Simulator captures with 18 sample workouts across six weeks. Original PNGs and opaque, full-quality JPEG copies at native resolution. Choose up to 10 feature or theme images for your App Store listing. The tip jar image is for the separate IAP review field.</p>{"".join(sections)}</main></html>'
(root / "index.html").write_text(page)
(root / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
(root / "README.txt").write_text("BodVod real simulator screenshots\n\nOpen index.html to browse all images.\nraw/ and themes/ contain original 1206 x 2622 PNG captures.\nupload-ready/ contains opaque JPEG versions at quality 100 and the same dimensions.\nreview/ contains the Tip jar image for the IAP Review Information screenshot field, when available.\nThe Tip jar uses the local Apple StoreKit test configuration, with test USD prices.\nDummy workout data is enabled only in Debug simulator screenshot mode.\n")
(root / "iap-review-notes.txt").write_text("Optional, repeatable tip to support BodVod’s development. It unlocks no content, features, characters, themes, or coins. The app remains fully usable without payment. Find it in Settings > App > Tip jar. No sign-in is required. Custom tip purchases 1–10 units of the Small tip consumable and shows the localized total before Apple confirms payment. No fourth product is needed.\n")
archive = root.parent / "BodVod-screenshots.zip"
with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
    for path in sorted(root.rglob("*")):
        if path.is_file():
            z.write(path, Path(root.name) / path.relative_to(root))
print(f"Packaged {len(manifest)} screenshots: {archive}")
