#!/usr/bin/env bash
set -euo pipefail

# ThemeData constants.
readonly RADIUS='0.9'
readonly SURFACE_OPACITY='0.6'
readonly SURFACE_BLUR='30'

# Opacity passed to _getLightDefaultColor/_getDarkDefaultColor in the Dart
# version. This is separate from ThemeData.surfaceOpacity above.
readonly COLOR_SCHEME_SURFACE_OPACITY='0.125'

# getContrastColor() factors from the Dart version.
readonly LIGHT_EXTRA_TRANSP_CONTRAST='0.075'
readonly DARK_EXTRA_TRANSP_CONTRAST='0.0'

# Each value is a (light accentForeground, dark accentForeground) pair.
# Colors are ARGB hex values, matching Flutter's Color(0xAARRGGBB) notation.
declare -A ACCENT_COLORS=(
  [jappeos-blackwhite]='0xFF171717,0xFFFAFAFA'
  [jappeos-blue]='0xFF2563EB,0xFF60A5FA'
)

usage() {
  cat <<'EOF'
Usage: ./generate_themes.sh [color-name|all] [output-directory]

Examples:
  ./generate_themes.sh blackwhite ./themes
  ./generate_themes.sh blue ./themes
  ./generate_themes.sh all ./themes

With no color name, all entries in ACCENT_COLORS are generated.
Each entry creates <output-directory>/<color-name>.json.
EOF
}

if [[ "${1:-}" == '-h' || "${1:-}" == '--help' ]]; then
  usage
  exit 0
fi

if (( $# > 2 )); then
  usage >&2
  exit 2
fi

requested_color="${1:-all}"
output_dir="${2:-./themes}"
mkdir -p -- "$output_dir"

write_theme() {
  local name="$1"
  local pair="$2"
  local light_accent dark_accent
  local output_file

  IFS=',' read -r light_accent dark_accent <<< "$pair"
  if [[ -z "$light_accent" || -z "$dark_accent" ]]; then
    printf 'Invalid accent pair for %s: %s\n' "$name" "$pair" >&2
    return 1
  fi

  output_file="${output_dir%/}/${name}.json"

  python3 - \
    "$output_file" \
    "$light_accent" \
    "$dark_accent" \
    "$RADIUS" \
    "$SURFACE_OPACITY" \
    "$SURFACE_BLUR" \
    "$COLOR_SCHEME_SURFACE_OPACITY" \
    "$LIGHT_EXTRA_TRANSP_CONTRAST" \
    "$DARK_EXTRA_TRANSP_CONTRAST" <<'PYTHON'
import json
import math
import re
import sys
from pathlib import Path

(
    output_path,
    light_accent_text,
    dark_accent_text,
    radius_text,
    surface_opacity_text,
    surface_blur_text,
    color_scheme_opacity_text,
    light_contrast_text,
    dark_contrast_text,
) = sys.argv[1:]


def dart_round(value: float) -> int:
    """Match Dart's round() for the non-negative values used for channels."""
    return math.floor(value + 0.5)


def parse_argb(value: str) -> tuple[int, int, int, int]:
    """Parse 0xAARRGGBB, #AARRGGBB, or #RRGGBB into (A, R, G, B)."""
    text = value.strip()
    if text.lower().startswith("0x"):
        text = text[2:]
    elif text.startswith("#"):
        text = text[1:]

    if not re.fullmatch(r"[0-9a-fA-F]{6}|[0-9a-fA-F]{8}", text):
        raise ValueError(
            f"Invalid color {value!r}; expected 0xAARRGGBB or #RRGGBB."
        )

    if len(text) == 6:
        text = "FF" + text

    argb = int(text, 16)
    return (
        (argb >> 24) & 0xFF,
        (argb >> 16) & 0xFF,
        (argb >> 8) & 0xFF,
        argb & 0xFF,
    )


def format_argb(color: tuple[int, int, int, int]) -> str:
    a, r, g, b = color
    return f"0x{a:02X}{r:02X}{g:02X}{b:02X}"


def get_contrast_color(
    color: tuple[int, int, int, int], luminance_contrast: float
) -> tuple[int, int, int, int]:
    """Port of the supplied Dart getContrastColor()/HSLColor conversion."""
    if not 0.0 <= luminance_contrast <= 1.0:
        raise ValueError("luminanceContrast must be between 0.0 and 1.0")

    alpha_byte, red_byte, green_byte, blue_byte = color
    red = red_byte / 255.0
    green = green_byte / 255.0
    blue = blue_byte / 255.0

    maximum = max(red, green, blue)
    minimum = min(red, green, blue)
    delta = maximum - minimum

    # Flutter's HSLColor.fromColor() / _getHue().
    if maximum == 0.0 or delta == 0.0:
        hue = 0.0
    elif maximum == red:
        hue = 60.0 * (((green - blue) / delta) % 6.0)
    elif maximum == green:
        hue = 60.0 * (((blue - red) / delta) + 2.0)
    else:
        hue = 60.0 * (((red - green) / delta) + 4.0)

    lightness = (maximum + minimum) / 2.0
    if minimum == maximum:
        saturation = 0.0
    else:
        denominator = 1.0 - abs(2.0 * lightness - 1.0)
        saturation = max(0.0, min(1.0, delta / denominator))

    # The supplied extension's contrast adjustment.
    if lightness >= 0.5:
        target_lightness = lightness - (lightness * luminance_contrast)
    else:
        target_lightness = lightness + ((1.0 - lightness) * luminance_contrast)

    # Flutter's HSLColor.toColor() / _colorFromHue().
    chroma = (1.0 - abs(2.0 * target_lightness - 1.0)) * saturation
    secondary = chroma * (1.0 - abs(((hue / 60.0) % 2.0) - 1.0))
    match = target_lightness - chroma / 2.0

    if hue < 60.0:
        out_red, out_green, out_blue = chroma, secondary, 0.0
    elif hue < 120.0:
        out_red, out_green, out_blue = secondary, chroma, 0.0
    elif hue < 180.0:
        out_red, out_green, out_blue = 0.0, chroma, secondary
    elif hue < 240.0:
        out_red, out_green, out_blue = 0.0, secondary, chroma
    elif hue < 300.0:
        out_red, out_green, out_blue = secondary, 0.0, chroma
    else:
        out_red, out_green, out_blue = chroma, 0.0, secondary

    return (
        alpha_byte,
        dart_round((out_red + match) * 255.0),
        dart_round((out_green + match) * 255.0),
        dart_round((out_blue + match) * 255.0),
    )


def calculate_transparent_color_clamped(
    bg_color: tuple[int, int, int, int],
    bg_secondary_color: tuple[int, int, int, int],
    surface_opacity: float,
) -> tuple[int, int, int, int]:
    """Port of the supplied Dart _calculateTransparentColorClamped()."""
    if not 0.0 <= surface_opacity <= 1.0:
        raise ValueError("surfaceOpacity must be between 0.0 and 1.0")

    alpha_byte = dart_round(surface_opacity * 255.0)
    bg_a, bg_r, bg_g, bg_b = bg_color
    sec_a, sec_r, sec_g, sec_b = bg_secondary_color

    if alpha_byte == 0:
        if bg_color == bg_secondary_color:
            return (0, bg_r, bg_g, bg_b)
        return (0, 0, 0, 0)

    alpha = alpha_byte / 255.0

    def adjust_channel(background: int, target: int) -> int:
        adjusted = background + (target - background) / alpha
        return dart_round(max(0.0, min(255.0, adjusted)))

    return (
        alpha_byte,
        adjust_channel(bg_r, sec_r),
        adjust_channel(bg_g, sec_g),
        adjust_channel(bg_b, sec_b),
    )


radius = float(radius_text)
surface_opacity = float(surface_opacity_text)
surface_blur = int(surface_blur_text)
color_scheme_opacity = float(color_scheme_opacity_text)
light_contrast = float(light_contrast_text)
dark_contrast = float(dark_contrast_text)


def make_theme(dark: bool, accent_foreground_text: str) -> dict:
    accent_foreground = parse_argb(accent_foreground_text)
    bg_color = parse_argb("0xFF0A0A0A" if dark else "0xFFFFFFFF")
    extra_contrast = dark_contrast if dark else light_contrast

    def transparent_from(hex_color: str, contrast: float = extra_contrast) -> str:
        source = parse_argb(hex_color)
        contrasted = get_contrast_color(source, contrast)
        result = calculate_transparent_color_clamped(
            bg_color, contrasted, color_scheme_opacity
        )
        return format_argb(result)

    # The user-selected accent is the foreground color. Both accent surface
    # fields are derived from it with the same HSL + alpha-clamping math.
    accent_surface = transparent_from(format_argb(accent_foreground))
    accent_foreground_hex = format_argb(accent_foreground)

    if not dark:
        scheme = {
            "brightness": "light",
            "background": "0xFFFFFFFF",
            "foreground": "0xFF0A0A0A",
            "card": "0xFFFFFFFF",
            "cardForeground": "0xFF0A0A0A",
            "popover": "0xFFFFFFFF",
            "popoverForeground": "0xFF0A0A0A",
            "primary": "0xFF171717",
            "primaryForeground": "0xFFFAFAFA",
            "secondary": transparent_from("0xFFF5F5F5"),
            "secondaryForeground": "0xFF171717",
            "muted": transparent_from("0xFFF5F5F5"),
            "mutedForeground": "0xFF737373",
            "accent": accent_surface,
            "accentForeground": accent_foreground_hex,
            "destructive": "0xFFE7000B",
            "destructiveForeground": "0x00000000",
            "border": "0xFFE5E5E5",
            "input": transparent_from("0xFFE5E5E5"),
            "ring": "0xFFA1A1A1",
            "chart1": "0xFFF54900",
            "chart2": "0xFF009689",
            "chart3": "0xFF104E64",
            "chart4": "0xFFFFB900",
            "chart5": "0xFFFE9A00",
            "sidebar": transparent_from("0xFFFAFAFA", 0.0),
            "sidebarForeground": "0xFF0A0A0A",
            "sidebarPrimary": "0xFF171717",
            "sidebarPrimaryForeground": "0xFFFAFAFA",
            "sidebarAccent": accent_surface,
            "sidebarAccentForeground": accent_foreground_hex,
            "sidebarBorder": "0xFFE5E5E5",
            "sidebarRing": "0xFFA1A1A1",
        }
    else:
        scheme = {
            "brightness": "dark",
            "background": "0xFF0A0A0A",
            "foreground": "0xFFFAFAFA",
            "card": "0xFF171717",
            "cardForeground": "0xFFFAFAFA",
            "popover": "0xFF171717",
            "popoverForeground": "0xFFFAFAFA",
            "primary": "0xFFE5E5E5",
            "primaryForeground": "0xFF171717",
            "secondary": transparent_from("0xFF262626"),
            "secondaryForeground": "0xFFFAFAFA",
            "muted": transparent_from("0xFF262626"),
            "mutedForeground": "0xFFA1A1A1",
            "accent": accent_surface,
            "accentForeground": accent_foreground_hex,
            "destructive": "0xFFFF6467",
            "destructiveForeground": "0x00000000",
            "border": "0x1AFFFFFF",
            "input": transparent_from("0x26FFFFFF"),
            "ring": "0xFF737373",
            "chart1": "0xFF1447E6",
            "chart2": "0xFF00BC7D",
            "chart3": "0xFFFE9A00",
            "chart4": "0xFFAD46FF",
            "chart5": "0xFFFF2056",
            "sidebar": transparent_from("0xFF171717", 0.0),
            "sidebarForeground": "0xFFFAFAFA",
            "sidebarPrimary": "0xFF1447E6",
            "sidebarPrimaryForeground": "0xFFFAFAFA",
            "sidebarAccent": accent_surface,
            "sidebarAccentForeground": accent_foreground_hex,
            "sidebarBorder": "0x1AFFFFFF",
            "sidebarRing": "0xFF737373",
        }

    return {
        # shadcn_flutter expects #AARRGGBB for both fixed and computed colors.
        "colorScheme": {
            key: value.replace("0x", "#", 1) if key != "brightness" else value
            for key, value in scheme.items()
        },
        "radius": radius,
        "surfaceOpacity": surface_opacity,
        "surfaceBlur": surface_blur,
    }


result = {
    "light": make_theme(False, light_accent_text),
    "dark": make_theme(True, dark_accent_text),
}

path = Path(output_path)
path.parent.mkdir(parents=True, exist_ok=True)
path.write_text(json.dumps(result, indent=4) + "\n", encoding="utf-8")
print(f"Generated {path}")
PYTHON
}

if [[ "$requested_color" == 'all' ]]; then
  while IFS= read -r name; do
    write_theme "$name" "${ACCENT_COLORS[$name]}"
  done < <(printf '%s\n' "${!ACCENT_COLORS[@]}" | sort)
else
  if [[ -z "${ACCENT_COLORS[$requested_color]+x}" ]]; then
    printf 'Unknown color name: %s\n\n' "$requested_color" >&2
    usage >&2
    exit 2
  fi
  write_theme "$requested_color" "${ACCENT_COLORS[$requested_color]}"
fi
