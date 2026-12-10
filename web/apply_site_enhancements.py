"""Attach source-controlled UI enhancements to the generated GitHub Pages HTML.

Run after web/build_site.py, before uploading builds/web-website.
"""

from pathlib import Path
import shutil

SITE = Path("builds/web-website")
SOURCE_ASSETS = Path(__file__).resolve().parent / "site_enhancements"
DEST_ASSETS = SITE / "site_enhancements"

STYLESHEETS = ("game-canvas.css", "floating-toc.css", "fullscreen-control.css",)
SCRIPTS = ("floating-toc.js", "fullscreen-control.js", "fullscreen-shortcut.js",)


def main() -> None:
    index = SITE / "index.html"
    if not index.is_file():
        raise SystemExit(f"Site HTML not found: {index}")

    html = index.read_text(encoding="utf-8")
    if "</head>" not in html or "</body>" not in html:
        raise SystemExit("Generated HTML lacks </head> or </body>; inspect website generator.")

    DEST_ASSETS.mkdir(parents=True, exist_ok=True)
    head_tags: list[str] = []
    body_tags: list[str] = []

    for name in STYLESHEETS:
        shutil.copy2(SOURCE_ASSETS / name, DEST_ASSETS / name)
        asset_id = "dds-" + name.replace(".", "-")
        if f'id="{asset_id}"' not in html:
            head_tags.append(
                f'<link id="{asset_id}" rel="stylesheet" href="site_enhancements/{name}">'
            )

    for name in SCRIPTS:
        shutil.copy2(SOURCE_ASSETS / name, DEST_ASSETS / name)
        asset_id = "dds-" + name.replace(".", "-")
        if f'id="{asset_id}"' not in html:
            body_tags.append(
                f'<script id="{asset_id}" defer src="site_enhancements/{name}"></script>'
            )

    if head_tags:
        html = html.replace("</head>", "\n".join(head_tags) + "\n</head>", 1)
    if body_tags:
        html = html.replace("</body>", "\n".join(body_tags) + "\n</body>", 1)

    index.write_text(html, encoding="utf-8")
    print("Site UI enhancements applied:", *STYLESHEETS, *SCRIPTS)


if __name__ == "__main__":
    main()