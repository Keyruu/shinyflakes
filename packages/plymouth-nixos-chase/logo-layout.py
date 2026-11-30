"""Makes the source logo's snowflake bigger than its wordmark.

Our own addition (not upstream): upstream draws the official lockup as-is, where
the snowflake is 1.5x the height of the "NixOS" wordmark's capitals. This scales
the snowflake up around the origin and moves the wordmark below it, then sets a
viewBox that fits the result.

Only the wrapping changes: the six <polygon> lambdas stay untouched, because
logo-chase.py needs exactly those six to animate them.

Usage: python3 logo-layout.py <in.svg> <out.svg> <scale> <gap>
  scale  snowflake size against the source logo (1.0 = untouched)
  gap    space between snowflake and wordmark, as a share of the snowflake height
"""
import re
import sys
from pathlib import Path

svg_path, out_path, scale, gap_ratio = sys.argv[1], Path(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
svg = Path(svg_path).read_text()

# Geometry of the pinned logo: the snowflake is centered on the origin and
# 1995.32 units tall; the wordmark starts at y=1304.43 and is 4465.47 x 1381.
HALF_H = 997.6612651596733
LOGOMARK_W = 2304.0
WORDMARK_W, WORDMARK_H, WORDMARK_TOP = 4465.4697265625, 1381.0, 1304.4300404257956

logo_h = 2 * HALF_H * scale
gap = gap_ratio * logo_h
width = max(LOGOMARK_W * scale, WORDMARK_W)
height = logo_h + gap + WORDMARK_H
# Push the wordmark down so it sits `gap` below the scaled snowflake.
dy = HALF_H * scale + gap - WORDMARK_TOP

wordmark = re.search(r'<g transform="translate\(([-\d.]+) ([-\d.]+)\)">', svg)
if not wordmark:
    sys.exit(f"no wordmark group in {svg_path}")
svg = (svg[:wordmark.start()]
       + f'<g transform="translate({wordmark.group(1)} {float(wordmark.group(2)) + dy:.2f})">'
       + svg[wordmark.end():])

# The lambdas are the first children after <defs>; scale them about the origin.
svg = svg.replace('</defs>', f'</defs><g transform="scale({scale})">', 1)
svg = svg.replace('<g transform="translate(', '</g><g transform="translate(', 1)

viewbox = re.search(r'viewBox="[^"]*"', svg)
svg = svg.replace(
    viewbox.group(0),
    f'viewBox="{-width / 2:.2f} {-HALF_H * scale:.2f} {width:.2f} {height:.2f}"',
    1,
)
out_path.write_text(svg)
