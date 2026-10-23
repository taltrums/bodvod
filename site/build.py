#!/usr/bin/env python3
"""Build the public web pages from PRIVACY.md and TERMS.md.

App Store Connect needs a public privacy policy, terms and support page, and the
repository is private, so these pages are what gets hosted. The text comes from the
same Markdown files the app's own screens mirror, so run this after changing either:

    python3 site/build.py

It writes site/public/, which is what gets hosted (the public taltrums/bodvod-site
repository, on GitHub Pages). Only the small Markdown subset those two files use is
handled: headings, paragraphs, **bold**, `code`, [links](url) and <url>.
"""

import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
OUT = SITE / "public"

# Shown on the support page. Empty until there is a support address, in which
# case the page says one is coming instead of showing a contact box.
SUPPORT_EMAIL = ""


def inline(text: str) -> str:
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"&lt;(https?://[^&]+)&gt;", r'<a href="\1">\1</a>', text)
    return text


def markdown_to_html(source: str) -> tuple[str, str]:
    """Return the page title and the body HTML."""
    blocks = [b.strip() for b in source.strip().split("\n\n")]
    title = blocks.pop(0).lstrip("# ").strip()
    # The second block in both files is a note for developers about where the
    # in-app copy lives, which doesn't belong on the public page.
    blocks = [b for b in blocks if not b.startswith("The same ")]
    parts = []
    for block in blocks:
        joined = " ".join(line.strip() for line in block.splitlines())
        if block.startswith("## "):
            parts.append(f"<h2>{inline(joined[3:])}</h2>")
        elif block.startswith("Effective "):
            parts.append(f'<p class="meta">{inline(joined)}</p>')
        else:
            parts.append(f"<p>{inline(joined)}</p>")
    return title, "\n".join(parts)


def page(title: str, body: str, current: str) -> str:
    nav = []
    for href, label in [
        ("index.html", "BodVod"),
        ("privacy.html", "Privacy"),
        ("terms.html", "Terms"),
        ("support.html", "Support"),
    ]:
        attr = ' aria-current="page"' if href == current else ""
        nav.append(f'<a href="{href}"{attr}>{label}</a>')
    template = (SITE / "template.html").read_text()
    return (
        template.replace("{{title}}", html.escape(title))
        .replace("{{nav}}", "\n      ".join(nav))
        .replace("{{body}}", body)
    )


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, out in [("PRIVACY.md", "privacy.html"), ("TERMS.md", "terms.html")]:
        title, body = markdown_to_html((ROOT / name).read_text())
        body = body.replace(
            "through the support link on BodVod's App Store page",
            'on the <a href="support.html">support page</a>',
        )
        (OUT / out).write_text(page(title, f"<h1>{html.escape(title)}</h1>\n{body}", out))

    for name in ["index.html", "support.html"]:
        source = (SITE / name).read_text()
        title = re.search(r"<h1>(.*?)</h1>", source).group(1)
        if SUPPORT_EMAIL:
            source = re.sub(r"<!-- no-email -->.*?<!-- /no-email -->\n", "", source, flags=re.S)
        else:
            source = re.sub(r"<!-- email -->.*?<!-- /email -->\n", "", source, flags=re.S)
        body = re.sub(r"<!-- /?(no-)?email -->", "", source)
        body = body.replace("{{email}}", html.escape(SUPPORT_EMAIL))
        (OUT / name).write_text(page(title, body, name))

    (OUT / "icon.png").write_bytes((SITE / "icon.png").read_bytes())

    if not SUPPORT_EMAIL:
        print("warning: SUPPORT_EMAIL is not set yet", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
