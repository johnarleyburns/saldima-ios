#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Makes the website's small pictures from those of the `screenshots` workflow.

    site-pictures.py PICTURES
"""
import sys
from pathlib import Path

from PIL import Image

out = Path(__file__).resolve().parent.parent / "site/assets"
for file in sorted(Path(sys.argv[1]).rglob("*.jpg")):
    image = Image.open(file)
    width = 660 if "iphone" in file.parent.name else 1032
    folder = out / file.parent.name
    folder.mkdir(parents=True, exist_ok=True)
    image.resize((width, round(image.height * width / image.width)), Image.LANCZOS).save(folder / f"{file.stem}.webp", quality=82, method=6)
