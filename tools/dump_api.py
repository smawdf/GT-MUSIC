"""Dump real constructor signatures from the liquid_glass_widgets package.

Guessing a library API is how you ship code that does not compile. This reads
the installed package source and prints each requested constructor verbatim.
"""
import re
import sys
from pathlib import Path

BASE = Path(
    r"C:\Users\Administrator\AppData\Local\Pub\Cache\hosted\pub.dev"
    r"\liquid_glass_widgets-1.13.0\lib\widgets"
)

TARGETS = {
    "containers/glass_card.dart": "GlassCard",
    "containers/glass_list_tile.dart": "GlassListTile",
    "containers/glass_grouped_section.dart": "GlassGroupedSection",
    "containers/glass_divider.dart": "GlassDivider",
    "input/glass_search_bar.dart": "GlassSearchBar",
    "interactive/glass_switch.dart": "GlassSwitch",
    "interactive/glass_chip.dart": "GlassChip",
    "interactive/glass_icon_button.dart": "GlassIconButton",
    "interactive/glass_slider.dart": "GlassSlider",
    "interactive/glass_button.dart": "GlassButton",
    "overlays/glass_modal_sheet.dart": "GlassModalSheet",
    "overlays/glass_toast.dart": "GlassToast",
    "surfaces/glass_scaffold.dart": "GlassScaffold",
    "surfaces/shared/tab_bar_extra_button.dart": "GlassTabBarExtraButton",
    "feedback/glass_progress_indicator.dart": "GlassProgressIndicator",
}


def dump(path: Path, cls: str) -> str:
    if not path.exists():
        return f"### MISSING FILE {path.name}"
    src = path.read_text(encoding="utf-8", errors="replace")
    m = re.search(r"\n\s*(?:const\s+)?" + cls + r"\(\{", src)
    if not m:
        m = re.search(r"\n\s*(?:const\s+)?" + cls + r"\([^)]*\)\s*[;:{]", src)
    if not m:
        return f"### {cls}: no ctor found in {path.name}"
    seg = src[m.start(): m.start() + 6000]
    end = re.search(r"\n\s*\)\s*[:;]", seg)
    body = seg[: end.end()] if end else seg[:2500]
    return f"### {cls}  <- {path.name}\n{body}"


def main() -> None:
    wanted = sys.argv[1:]
    items = TARGETS.items()
    if wanted:
        items = [(f, c) for f, c in TARGETS.items() if c in wanted]
    for rel, cls in items:
        print(dump(BASE / rel, cls))
        print()


if __name__ == "__main__":
    main()
