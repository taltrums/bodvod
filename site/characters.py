"""The training characters, drawn as SVG for the home page.

A port of FigurePainter in Packages/BodVodKit/Sources/BodVodUI/TrainingCharacter.swift,
so the site shows the same Kai, Mira, Ember and Pebble the app draws, at any level
from 0 (rank E, the start) to 1 (the top of rank S). It uses the Midnight theme's
colours. If the drawing in the app changes, change it here too.

In site/index.html, {{character kai 0.5}} becomes Kai at level 0.5.
"""

import itertools
import re

WIDTH = 100
HEIGHT = 140

# Midnight, dark: accentBright, surfaceRaised and system.
BODY = "#6da7ec"
TRIM = "#151a21"
GLOW = "#5cc8ff"

EMBER_FLAME = "#ff7a2e"
EMBER_CORE = "#ffd17a"
EMBER_EYE = "#3b1705"

PEBBLE_STONE = "#7d8a99"
PEBBLE_BELLY = "#5c6975"
PEBBLE_CRYSTAL = "#8fe3d9"
PEBBLE_EYE = "#bff5f0"

_ids = itertools.count(1)


def _n(value: float) -> str:
    return f"{value:.2f}".rstrip("0").rstrip(".")


def _lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


class _Painter:
    def __init__(self) -> None:
        self.parts: list[str] = []
        self.defs: list[str] = []

    def capsule(self, x1, y1, x2, y2, width, color):
        self.parts.append(
            f'<line x1="{_n(x1)}" y1="{_n(y1)}" x2="{_n(x2)}" y2="{_n(y2)}" '
            f'stroke="{color}" stroke-width="{_n(width)}" stroke-linecap="round"/>'
        )

    def ellipse(self, cx, cy, rx, ry, color, opacity=1.0):
        fade = "" if opacity >= 1 else f' fill-opacity="{_n(opacity)}"'
        self.parts.append(
            f'<ellipse cx="{_n(cx)}" cy="{_n(cy)}" rx="{_n(rx)}" ry="{_n(ry)}" '
            f'fill="{color}"{fade}/>'
        )

    def shape(self, color, commands, opacity=1.0):
        """commands: ("M", x, y), ("L", x, y) or ("Q", cx, cy, x, y), as in Path."""
        d = []
        for command in commands:
            letter, *numbers = command
            if letter == "Q":
                cx, cy, x, y = numbers
                d.append(f"Q{_n(cx)} {_n(cy)} {_n(x)} {_n(y)}")
            else:
                x, y = numbers
                d.append(f"{letter}{_n(x)} {_n(y)}")
        fade = "" if opacity >= 1 else f' fill-opacity="{_n(opacity)}"'
        self.parts.append(f'<path d="{" ".join(d)}Z" fill="{color}"{fade}/>')

    def aura(self, cx, cy, radius, color, opacity):
        gradient = f"aura{next(_ids)}"
        self.defs.append(
            f'<radialGradient id="{gradient}">'
            f'<stop offset="0" stop-color="{color}" stop-opacity="{_n(opacity)}"/>'
            f'<stop offset="1" stop-color="{color}" stop-opacity="0"/></radialGradient>'
        )
        self.parts.append(
            f'<circle cx="{_n(cx)}" cy="{_n(cy)}" r="{_n(radius)}" fill="url(#{gradient})"/>'
        )

    # Kai and Mira

    def human(self, t, is_mira):
        body, trim = BODY, TRIM
        self.aura(50, 72, _lerp(40, 62, t), GLOW, _lerp(0.15, 0.55, t))

        shoulder = _lerp(11, 15, t) if is_mira else _lerp(12.5, 21, t)
        waist = _lerp(8.5, 9.5, t) if is_mira else _lerp(10, 11.5, t)
        hip = _lerp(12, 13.5, t) if is_mira else _lerp(10.5, 12, t)
        upper_arm = _lerp(5, 7, t) if is_mira else _lerp(5.5, 10.5, t)
        forearm = _lerp(4.5, 6, t) if is_mira else _lerp(5, 8, t)
        thigh = _lerp(8, 10, t) if is_mira else _lerp(8, 12, t)
        shin = _lerp(6, 7.5, t) if is_mira else _lerp(6, 8.5, t)
        neck = _lerp(5, 6, t) if is_mira else _lerp(5.5, 9, t)
        deltoid_x = _lerp(4, 5, t) if is_mira else _lerp(4.5, 8, t)
        deltoid_y = _lerp(4, 5, t) if is_mira else _lerp(4.5, 7, t)

        for side in (-1, 1):
            hip_x = 50 + side * (hip - 4.5)
            knee_x = 50 + side * (hip - 3.5)
            ankle_x = 50 + side * (hip - 3)
            self.capsule(hip_x, 80, knee_x, 104, thigh, body)
            self.capsule(knee_x, 104, ankle_x, 126, shin, body)
            self.ellipse(ankle_x + side * 1.5, 129, 5, 2.6, body)

        self.shape(body, [
            ("M", 50 - shoulder, 38),
            ("Q", 50 - shoulder - 1, 52, 50 - waist, 66),
            ("L", 50 - hip, 82),
            ("L", 50 + hip, 82),
            ("L", 50 + waist, 66),
            ("Q", 50 + shoulder + 1, 52, 50 + shoulder, 38),
            ("Q", 50, _lerp(34, 32, t), 50 - shoulder, 38),
        ])

        self.capsule(50, 28, 50, 37, neck, body)
        if is_mira:
            self.ellipse(50, 19, 10.5, 11, body)
            self.capsule(58, 14, 63, 34, 6, body)
        self.ellipse(50, 21, _lerp(9, 9.3, t), 10, body)

        for side in (-1, 1):
            shoulder_x = 50 + side * (shoulder - 1.5)
            elbow_x = 50 + side * (shoulder + _lerp(2.5, 4, t))
            hand_x = 50 + side * (shoulder + _lerp(2, 3, t))
            self.ellipse(shoulder_x, 40, deltoid_x, deltoid_y, body)
            self.capsule(shoulder_x, 41, elbow_x, 58, upper_arm, body)
            self.capsule(elbow_x, 58, hand_x, 75, forearm, body)
            self.ellipse(hand_x, 78, _lerp(3, 3.4, t), _lerp(3.4, 3.8, t), body)

        self.shape(trim, [
            ("M", 50 - hip - 0.5, 76),
            ("L", 50 + hip + 0.5, 76),
            ("L", 50 + hip + 1.5, 90),
            ("L", 52, 90),
            ("L", 50, 85),
            ("L", 48, 90),
            ("L", 50 - hip - 1.5, 90),
        ])
        if is_mira:
            self.shape(trim, [
                ("M", 50 - shoulder + 1.5, 45),
                ("L", 50 + shoulder - 1.5, 45),
                ("L", 50 + waist + 1.5, 55),
                ("L", 50 - waist - 1.5, 55),
            ])

        for side in (-1, 1):
            self.ellipse(50 + side * 3.6, 21, 1.5, _lerp(1.2, 1.6, t), "#fff", _lerp(0.6, 1, t))

    # Ember

    def ember(self, t):
        scale = _lerp(0.62, 1, t)

        def p(x, y):
            return 50 + (x - 50) * scale, 128 + (y - 128) * scale

        self.aura(50, 82, _lerp(34, 60, t), EMBER_FLAME, _lerp(0.25, 0.6, t))
        bx, by = p(50, 104)
        self.ellipse(bx, by, 30 * scale, 24 * scale, EMBER_FLAME)

        for index in range(5):
            spread = (index - 2) / 2
            shown = min(1, 2 * t) if index in (0, 4) else 1
            height = _lerp(30, 46, t) * (1 - 0.35 * abs(spread)) * (0.4 + 0.6 * shown)
            x = 50 + spread * 20
            self.shape(EMBER_FLAME, [
                ("M", *p(x - 9, 96)),
                ("Q", *p(x - 8, 96 - height * 0.5), *p(x + spread * 6, 96 - height)),
                ("Q", *p(x + 8, 96 - height * 0.4), *p(x + 9, 96)),
            ], opacity=0.4 + 0.6 * shown)

        cx, cy = p(50, 108)
        self.ellipse(cx, cy, 17 * scale, 14 * scale, EMBER_CORE, 0.9)

        for side in (-1, 1):
            shoulder = p(50 + side * 26, 104)
            hand = p(50 + side * _lerp(33, 38, t), _lerp(110, 96, t))
            self.capsule(*shoulder, *hand, _lerp(5, 8, t) * scale, EMBER_FLAME)
            fx, fy = p(50 + side * 12, 127)
            self.ellipse(fx, fy, 7 * scale, 3.5 * scale, EMBER_FLAME)
            ex, ey = p(50 + side * 7, 102)
            self.ellipse(ex, ey, 2.6 * scale, _lerp(3.4, 3.8, t) * scale, EMBER_EYE)

    # Pebble

    def pebble(self, t):
        scale = _lerp(0.62, 1, t)

        def p(x, y):
            return 50 + (x - 50) * scale, 128 + (y - 128) * scale

        self.aura(50, 88, _lerp(34, 60, t), PEBBLE_CRYSTAL, _lerp(0.2, 0.5, t))

        order = [2, 1, 0, 1, 2]
        for index in range(5):
            spread = (index - 2) / 2
            shown = min(1, t * 5 - order[index] * 1.2)
            if shown <= 0:
                continue
            height = _lerp(10, 22, shown) * (1 - 0.3 * abs(spread))
            base = 74 + abs(spread) * 6
            self.shape(PEBBLE_CRYSTAL, [
                ("M", *p(50 + spread * 18 - 5, base)),
                ("L", *p(50 + spread * 22, base - height)),
                ("L", *p(50 + spread * 18 + 5, base)),
            ], opacity=0.5 + 0.5 * shown)

        bx, by = p(50, 100)
        self.ellipse(bx, by, _lerp(30, 32, t) * scale, 28 * scale, PEBBLE_STONE)
        lx, ly = p(50, 108)
        self.ellipse(lx, ly, 16 * scale, 12 * scale, PEBBLE_BELLY, 0.8)

        for side in (-1, 1):
            reach = _lerp(34, 40, t)
            shoulder = p(50 + side * 27, 96)
            wrist = p(50 + side * reach, 114)
            self.capsule(*shoulder, *wrist, _lerp(8, 12, t) * scale, PEBBLE_STONE)
            fx, fy = p(50 + side * reach, 117)
            self.ellipse(fx, fy, _lerp(5, 8, t) * scale, _lerp(5, 7, t) * scale, PEBBLE_STONE)
            ox, oy = p(50 + side * 13, 128)
            self.ellipse(ox, oy, 9 * scale, 4 * scale, PEBBLE_STONE)
            ex, ey = p(50 + side * 9, 94)
            self.ellipse(ex, ey, 2.8 * scale, 2.2 * scale, PEBBLE_EYE)


def figure(character: str, level: float) -> str:
    """One character at one level, as an inline SVG the page describes in its text."""
    t = min(max(level, 0.0), 1.0)
    painter = _Painter()
    if character in ("kai", "mira"):
        painter.human(t, is_mira=character == "mira")
    elif character == "ember":
        painter.ember(t)
    elif character == "pebble":
        painter.pebble(t)
    else:
        raise ValueError(f"no character called {character}")
    defs = f"<defs>{''.join(painter.defs)}</defs>" if painter.defs else ""
    return (
        f'<svg class="figure" viewBox="0 0 {WIDTH} {HEIGHT}" aria-hidden="true" '
        f'focusable="false">{defs}{"".join(painter.parts)}</svg>'
    )


PLACEHOLDER = re.compile(r"\{\{character (\w+) ([0-9.]+)\}\}")


def fill(text: str) -> str:
    """Replaces every {{character name level}} in text with that drawing."""
    return PLACEHOLDER.sub(lambda m: figure(m.group(1), float(m.group(2))), text)
