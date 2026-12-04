#!/usr/bin/env python3
"""Writes appcast.xml, the feed Radio Menu's updater (Sparkle) reads to find a new version.

Each release attaches its own appcast.xml, and the app reads the one at
releases/latest/download/appcast.xml, so the feed only ever needs the newest version.

Usage: appcast.py VERSION ZIP SIGNATURE REPO_URL NOTES_FILE OUT
  SIGNATURE   the zip's EdDSA signature, from `sign_update -p`
  NOTES_FILE  what's new, as text: paragraphs, and "- " lines for lists
"""
import html
import os
import sys
from email.utils import formatdate


def notes_html(text: str) -> str:
    """Paragraphs and "- " bullet lists (with indented continuation lines) as simple HTML."""
    out, items, para = [], [], []

    def flush_para():
        if para:
            out.append("<p>" + html.escape(" ".join(para)) + "</p>")
            para.clear()

    def flush_items():
        if items:
            out.append("<ul>" + "".join(f"<li>{html.escape(i)}</li>" for i in items) + "</ul>")
            items.clear()

    for line in text.splitlines():
        stripped = line.strip()
        if not stripped:
            flush_para()
            flush_items()
        elif stripped.startswith("- "):
            flush_para()
            items.append(stripped[2:])
        elif items and line.startswith(" "):
            items[-1] += " " + stripped
        else:
            flush_items()
            para.append(stripped)
    flush_para()
    flush_items()
    return "\n".join(out)


def main() -> None:
    version, zip_path, signature, repo_url, notes_file, out = sys.argv[1:7]
    with open(notes_file) as f:
        notes = notes_html(f.read())
    zip_name = os.path.basename(zip_path)
    tag = f"v{version}"
    feed = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Radio Menu</title>
    <link>{html.escape(repo_url)}</link>
    <item>
      <title>Radio Menu {html.escape(version)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(version)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>{html.escape(repo_url)}/releases/tag/{tag}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[{notes}]]></description>
      <enclosure url="{html.escape(repo_url)}/releases/download/{tag}/{html.escape(zip_name)}"
                 sparkle:edSignature="{html.escape(signature)}"
                 length="{os.path.getsize(zip_path)}"
                 type="application/octet-stream"/>
    </item>
  </channel>
</rss>
"""
    with open(out, "w") as f:
        f.write(feed)


if __name__ == "__main__":
    main()
