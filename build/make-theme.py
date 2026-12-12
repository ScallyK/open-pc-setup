#!/usr/bin/env python3
"""Draws the Ventoy boot menu images from payload/PCSetup/config/branding.json.

    python3 build/make-theme.py

Writes boot/ventoy/theme/background.png (1280x720: background colour, your logo if set, and an accent rule above the menu) and select_c.png / select_w.png (the highlight bar).
When build/shop/shop.json exists, its branding is laid over branding.json and the images go to build/shop/theme instead, which make-usb copies to the drive.
The Shop settings window on Windows draws the same images itself, so this script is only needed on macOS and Linux.
Needs Pillow (pip install pillow). Run it again after changing your logo or colours.
"""

import json
import pathlib
import sys

try:
    from PIL import Image, ImageDraw

except ImportError:
    sys.exit('make-theme.py needs Pillow: pip install pillow')

# Where the branding comes from and where the finished images go.
ROOT = pathlib.Path(__file__).resolve().parent.parent
BRANDING = ROOT / 'payload/PCSetup/config/branding.json'
ASSETS = ROOT / 'payload/PCSetup/assets'
OUT = ROOT / 'boot/ventoy/theme'

# The shop's own settings, saved by the Shop settings window or written by hand.
SHOP = ROOT / 'build/shop'

# Ventoy draws the menu on a 1280x720 screen.
IMAGE_WIDTH, IMAGE_HEIGHT = 1280, 720

# The colours used when branding.json leaves one out.
DEFAULTS = {'background': '#0E1016', 'surface': '#161A23', 'accent1': '#3B82F6', 'accent2': '#6366F1', 'accent3': '#8B5CF6'}


def rgb(hex_colour):

    """Turns '#RRGGBB' into an (R, G, B) tuple."""

    hex_digits = hex_colour.lstrip('#')

    return tuple(int(hex_digits[position:position + 2], 16) for position in (0, 2, 4))


def blend(start_colour, end_colour, fraction):

    """The colour a given fraction (0 to 1) of the way from start_colour to end_colour."""

    return tuple(round(start_colour[channel] + (end_colour[channel] - start_colour[channel]) * fraction) for channel in range(3))


def main():

    branding = json.loads(BRANDING.read_text(encoding='utf-8'))
    output_folder = OUT
    logo_folders = [ASSETS]

    # The shop's branding replaces branding.json's, colour by colour, and its logo is looked for in build/shop first.
    if (SHOP / 'shop.json').is_file():
        shop_branding = json.loads((SHOP / 'shop.json').read_text(encoding='utf-8-sig')).get('branding') or {}
        shop_colours = shop_branding.pop('colors', None) or {}

        branding.update(shop_branding)
        branding['colors'] = {**(branding.get('colors') or {}), **shop_colours}

        output_folder = SHOP / 'theme'
        logo_folders = [SHOP, ASSETS]

    colours = dict(DEFAULTS)

    # Only well-formed '#RRGGBB' values for colours this script knows replace the defaults.
    for key, value in (branding.get('colors') or {}).items():

        if key in colours and isinstance(value, str) and len(value) == 7 and value.startswith('#'):
            colours[key] = value

    background, accent1, accent2, accent3 = (rgb(colours[colour_name]) for colour_name in ('background', 'accent1', 'accent2', 'accent3'))

    image = Image.new('RGB', (IMAGE_WIDTH, IMAGE_HEIGHT), background)
    draw = ImageDraw.Draw(image)
    logo_name = pathlib.Path(branding.get('logo') or '').name   # file name only, from build/shop or assets/
    logo_paths = [logo_folder / logo_name for logo_folder in logo_folders if logo_name and (logo_folder / logo_name).is_file()]

    # The logo is scaled to fit a 440x250 box, centred across the top of the screen.
    if logo_paths:
        logo = Image.open(logo_paths[0]).convert('RGBA')
        logo.thumbnail((440, 250))
        image.paste(logo, ((IMAGE_WIDTH - logo.width) // 2, 40 + (250 - logo.height) // 2), logo)

    # Accent rule above the menu: accent1 -> accent2 -> accent3.
    rule_left, rule_right, rule_top = 340, 940, 312

    for column in range(rule_left, rule_right):

        # How far along the rule this column is, from 0 at the left end to 1 at the right.
        fraction = (column - rule_left) / (rule_right - rule_left)

        # The first half fades accent1 into accent2, the second half accent2 into accent3.
        if fraction < 0.5:
            colour = blend(accent1, accent2, fraction * 2)

        else:
            colour = blend(accent2, accent3, (fraction - 0.5) * 2)

        draw.line([(column, rule_top), (column, rule_top + 1)], fill=colour)

    output_folder.mkdir(parents=True, exist_ok=True)

    image.save(output_folder / 'background.png', optimize=True)

    # Highlight bar: a tinted centre (select_c) and an accent edge (select_w).
    center = blend(background, accent2, 0.28)
    Image.new('RGB', (8, 40), center).save(output_folder / 'select_c.png')

    edge = Image.new('RGB', (4, 40), center)
    ImageDraw.Draw(edge).rectangle([0, 0, 2, 39], fill=accent2)
    edge.save(output_folder / 'select_w.png')

    print(f'wrote {output_folder}/background.png, select_c.png, select_w.png')


if __name__ == '__main__':
    main()