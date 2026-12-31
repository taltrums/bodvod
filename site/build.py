#!/usr/bin/env python3
"""Build BodVod's public web pages: the home page, privacy policy, terms and support.

App Store Connect needs a public privacy policy, terms and support page, and the
repository is private, so these pages are what gets hosted. The policy and terms come
from the same Markdown files the app's own screens mirror, so run this after changing
either, or anything in site/:

    python3 site/build.py

It writes site/public/, which is what gets hosted (the public taltrums/bodvod-site
repository, on GitHub Pages). Only the small Markdown subset those two files use is
handled: headings, paragraphs, **bold**, `code`, [links](url) and <url>.

site/index.html and site/support.html hold each page's content; template.html wraps
every page in the same head, header and footer. characters.py draws the training
characters on the home page from the app's own drawing code. style.css, icon.png,
apple-touch-icon.png and og.png (the 1200 x 630 picture shown when a link to the site
is shared) are copied as they are.
"""

import html
import json
import re
import shutil
import sys
from pathlib import Path

import characters

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
OUT = SITE / "public"

# Where the pages are served. Canonical links, the sitemap and link previews use it,
# so change it here if the site moves to its own domain.
SITE_URL = "https://taltrums.github.io/bodvod-site/"

# Shown on every page. PRIVACY.md, TERMS.md and the app's own copies of them give the
# same address, and the build checks that they still do.
SUPPORT_EMAIL = "mohdtalha@oddlybuilt.net"

HOME_TITLE = "BodVod: workout planner and tracker for iPhone"
HOME_DESCRIPTION = (
    "BodVod plans each strength workout from what you log and explains every pick. "
    "Optional on-device AI, no BodVod account, and local storage on your iPhone."
)
DESCRIPTIONS = {
    "privacy.html": "How BodVod handles your data: no account, no server, and your "
    "workouts stored on iPhone with optional Garmin watch sync.",
    "terms.html": "The terms for using BodVod, the workout planner and tracker for "
    "iPhone, alongside Apple's standard licence for apps.",
    "support.html": "Get help with BodVod: how to reach the developer, and answers about "
    "backups, Apple Health, tips and exercise videos.",
}

NAV = [
    ("./#features", "Features"),
    ("./#ai", "AI"),
    ("privacy.html", "Privacy"),
    ("support.html", "Support"),
]

STATIC = ["style.css", "icon.png", "apple-touch-icon.png", "og.png", "tour.jpg"]

# Every place that gives the support email, so a change to one is caught.
EMAIL_SOURCES = [
    "PRIVACY.md",
    "TERMS.md",
    "Packages/BodVodKit/Sources/BodVodUI/PrivacyPolicyView.swift",
    "Packages/BodVodKit/Sources/BodVodUI/TermsOfUseView.swift",
]

# The policy and terms point to the App Store page for support, which only exists once
# the app is out. On the web they point to the support page instead.
APP_STORE_SUPPORT = "use the support link on BodVod's App Store page"
WEB_SUPPORT = 'see the <a href="support.html">support page</a>'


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


def app_details() -> str:
    """The home page's description of the app for search engines (schema.org)."""
    details = {
        "@context": "https://schema.org",
        "@type": "MobileApplication",
        "name": "BodVod",
        "description": HOME_DESCRIPTION,
        "url": SITE_URL,
        "image": SITE_URL + "icon.png",
        "operatingSystem": "iOS 17.0 or later",
        "applicationCategory": "HealthApplication",
        "inLanguage": "en",
        "featureList": [
            "Plans each strength workout from your log, your goal and your equipment",
            "Estimates recovery for each muscle from the sets you log",
            "Weekly sets for each muscle, spread across the days you train",
            "Progression by reps in reserve, only to weights you can load",
            "Optional on-device exercise suggestions with Apple Intelligence",
            "A training calendar with optional reminders",
            "Form guides for 193 exercises",
            "Progress charts and personal records",
            "A character on Today that grows as you train, ranked E to S",
            "Encrypted backups, with no account and no server",
        ],
        "author": {
            "@type": "Person",
            "name": "Mohd Talha",
            "email": "mailto:" + SUPPORT_EMAIL,
        },
    }
    text = json.dumps(details, indent=2, ensure_ascii=False).replace("</", "<\\/")
    return f'  <script type="application/ld+json">\n{text}\n  </script>'


def page(name: str, title: str, description: str, body: str, head: str = "") -> str:
    nav = []
    for href, label in NAV:
        attr = ' aria-current="page"' if href == name else ""
        nav.append(f'<a href="{href}"{attr}>{label}</a>')
    is_home = name == "index.html"
    fields = {
        "title": html.escape(title),
        "description": html.escape(description),
        "url": SITE_URL if is_home else SITE_URL + name,
        "site": SITE_URL,
        "nav": "\n        ".join(nav),
        "head": head,
        "body_class": "home" if is_home else "",
        "main_class": "" if is_home else "page",
        "body": body,
        "email": html.escape(SUPPORT_EMAIL),
    }
    text = (SITE / "template.html").read_text()
    for key, value in fields.items():
        text = text.replace("{{" + key + "}}", value)
    return text


def sitemap(names: list[str]) -> str:
    urls = [SITE_URL if n == "index.html" else SITE_URL + n for n in names]
    entries = "\n".join(f"  <url><loc>{html.escape(u)}</loc></url>" for u in urls)
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        f"{entries}\n</urlset>\n"
    )


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    problems = []

    for name in EMAIL_SOURCES:
        if SUPPORT_EMAIL not in (ROOT / name).read_text():
            problems.append(f"{name} doesn't give the support email {SUPPORT_EMAIL}")

    for name, out in [("PRIVACY.md", "privacy.html"), ("TERMS.md", "terms.html")]:
        title, body = markdown_to_html((ROOT / name).read_text())
        if APP_STORE_SUPPORT in body:
            body = body.replace(APP_STORE_SUPPORT, WEB_SUPPORT)
        else:
            problems.append(f"{name} no longer points to the App Store support link")
        body = f"<h1>{html.escape(title)}</h1>\n{body}"
        (OUT / out).write_text(page(out, title, DESCRIPTIONS[out], body))

    support = (SITE / "support.html").read_text()
    title = re.search(r"<h1>(.*?)</h1>", support).group(1)
    body = support.replace("{{email}}", html.escape(SUPPORT_EMAIL))
    (OUT / "support.html").write_text(page("support.html", title, DESCRIPTIONS["support.html"], body))

    home = (SITE / "index.html").read_text().replace("{{email}}", html.escape(SUPPORT_EMAIL))
    home = characters.fill(home)
    (OUT / "index.html").write_text(
        page("index.html", HOME_TITLE, HOME_DESCRIPTION, home, head=app_details())
    )

    for name in STATIC:
        shutil.copyfile(SITE / name, OUT / name)
    (OUT / "sitemap.xml").write_text(
        sitemap(["index.html", "privacy.html", "terms.html", "support.html"])
    )
    # GitHub Pages serves the files as they are, without running Jekyll over them.
    (OUT / ".nojekyll").write_text("")

    for problem in problems:
        print(f"warning: {problem}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
