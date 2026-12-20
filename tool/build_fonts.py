#!/usr/bin/env python3
"""Rebuild the bundled font subsets from the UI character inventory.

The app ships:
  * Iosevka for Latin/digits/symbols;
  * one Noto Sans SC subset per CJK language under fonts/noto/ (ja, zhHans,
    zhHant), loaded on demand by lib/ui/theme/app_fonts.dart;
  * the union Noto subsets in fonts/ are diagnostic build outputs and are not
    bundled.

Any character the UI can show must exist in one of the shipped subsets,
otherwise the text engine falls back to a platform font per glyph: on Windows
that is usually Microsoft YaHei, which looks visibly different from Noto Sans
SC (and only ships Regular and Bold, so a Medium request is resolved to a
different weight as well).

Inventory = printable ASCII + every non-ASCII character in lib/**/*.dart
(string literals, comments and the generated l10n files) + every string value
in lib/l10n/*.arb. Scanning whole files instead of parsing string literals is
deliberate: over-including a few comment-only characters costs a couple of
hundred bytes, while missing one costs a visual defect on Windows.

Pinned sources (do not change without re-checking the rendering):
  Noto Sans SC 2.004 (SIL OFL, see fonts/LICENSE-NotoSansSC.txt)
    https://github.com/notofonts/noto-cjk/releases/download/Sans2.004/18_NotoSansSC.zip
  Iosevka 34.9.1 (SIL OFL, see fonts/LICENSE-Iosevka.txt)
    https://github.com/be5invis/Iosevka/releases/download/v34.9.1/PkgTTC-Iosevka-34.9.1.zip
    Face "Iosevka" Regular (searched by name, not by index).

Usage:
  pip install fonttools
  python3 tool/build_fonts.py --noto-dir <dir with NotoSansSC-*.otf> \
      --iosevka-ttc <Iosevka.ttc>

Run test/font_coverage_test.dart afterwards (or `flutter test`) to verify the
result and to keep future UI strings from drifting outside the subsets.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path

from fontTools.ttLib import TTCollection, TTFont

REPO = Path(__file__).resolve().parents[1]
FONTS = REPO / "fonts"
SHARE_DIR = REPO / "deploy" / "cloudflare" / "share"
SHARE_FONTS = SHARE_DIR / "public" / "fonts"
SHARE_MANIFEST = SHARE_DIR / "poster-fonts.manifest.json"
SHARE_FONT_VERSION = "v1"

# 38 ARB keys rendered on the share poster (design §3.3).
POSTER_ARB_KEYS = (
    "sharePosterOperator",
    "sharePosterAnonymousOperator",
    "challengeAnonymous",
    "sharePosterScore",
    "sharePosterQsos",
    "sharePosterRate",
    "sharePosterAccuracy",
    "sharePosterDuration",
    "sharePosterDetails",
    "sharePosterCallsignErrors",
    "sharePosterExchangeErrors",
    "sharePosterDuplicates",
    "sharePosterPaused",
    "sharePosterSeed",
    "sharePosterEndedCompleted",
    "sharePosterEndedEarly",
    "sharePosterEndedPool",
    "sharePosterEndedReplay",
    "sharePosterScanPrompt",
    "sharePosterScanBody",
    "challengeVsTie",
    "challengeVsWin",
    "challengeVsBehind",
    "modeRun",
    "modeSearchAndPounce",
    "modePileup",
    "difficultyBeginner",
    "difficultyStandard",
    "difficultyAdvanced",
    "difficultyCustom",
    "difficultyCustomFrom",
    "accentAuto",
    "accentUs",
    "accentUk",
    "accentJapan",
    "accentRussia",
    "accentIndiaSea",
    "accentChina",
)

SHARE_CJK_LANGUAGES = (
    ("zh-Hans", "zhHans", "app_zh_Hans.arb"),
    ("zh-Hant", "zhHant", "app_zh_Hant.arb"),
    ("ja", "ja", "app_ja.arb"),
)

# Symbols the UI renders as text instead of an icon. Kept on Iosevka so they
# match the data typeface; every one of them must be present in the source.
IOSEVKA_SYMBOLS = {
    0x00A7,  # §
    0x00B7,  # ·
    0x00D7,  # ×
    0x2013,  # –
    0x2014,  # —
    0x2019,  # ’
    0x2026,  # …
    0x2192,  # →
    0x2715,  # ✕ (only Iosevka has it, Noto Sans SC does not)
}

NOTO_WEIGHTS = {
    "Regular": ("NotoSansSC-Regular.otf", "NotoSansSC-Regular-sub.otf"),
    "Medium": ("NotoSansSC-Medium.otf", "NotoSansSC-Medium-sub.otf"),
    "Bold": ("NotoSansSC-Bold.otf", "NotoSansSC-Bold-sub.otf"),
}

# Per-language bundles. Every ARB of the language feeds its subset; shared
# hard-coded UI characters come from lib/**/*.dart outside lib/l10n.
LANGUAGE_ARBS = {
    "ja": ("app_ja.arb",),
    "zhHans": ("app_zh.arb", "app_zh_Hans.arb"),
    "zhHant": ("app_zh_Hant.arb",),
}

# Distinct family names keep a language switch from colliding on the same
# family/weight pair. The theme lists all three as fallbacks, in SC/TC/JP order.
LANGUAGE_FAMILIES = {
    "ja": "Noto Sans JP",
    "zhHans": "Noto Sans SC",
    "zhHant": "Noto Sans TC",
}


def cmap_of(font: TTFont) -> set[int]:
    codepoints: set[int] = set()
    for table in font["cmap"].tables:
        if table.isUnicode():
            codepoints |= set(table.cmap.keys())
    return codepoints


def arb_strings(node: object) -> list[str]:
    if isinstance(node, str):
        return [node]
    if isinstance(node, dict):
        return [s for value in node.values() for s in arb_strings(value)]
    if isinstance(node, list):
        return [s for item in node for s in arb_strings(item)]
    return []


def inventory() -> set[int]:
    chars: set[int] = set(range(0x20, 0x7F))
    for path in sorted((REPO / "lib" / "l10n").glob("*.arb")):
        data = json.loads(path.read_text(encoding="utf-8"))
        for text in arb_strings(data):
            chars |= {ord(ch) for ch in text}
    for path in sorted((REPO / "lib").rglob("*.dart")):
        chars |= {ord(ch) for ch in path.read_text(encoding="utf-8") if ord(ch) > 0x7F}
    # Control characters never get a glyph and must not enter the subset.
    return {c for c in chars if not (c < 0x20 or 0x7F <= c <= 0x9F)}


def shared_dart_chars() -> set[int]:
    """Non-ASCII characters in app code, excluding the localization layer.

    The language ARBs are added separately per language; scanning them here
    would make every subset contain every language and defeat the split.
    """
    chars: set[int] = set()
    for path in sorted((REPO / "lib").rglob("*.dart")):
        if (REPO / "lib" / "l10n") in path.parents:
            continue
        chars |= {ord(ch) for ch in path.read_text(encoding="utf-8") if ord(ch) > 0x7F}
    return {c for c in chars if not (c < 0x20 or 0x7F <= c <= 0x9F)}


def arb_chars(*names: str) -> set[int]:
    chars: set[int] = set()
    for name in names:
        path = REPO / "lib" / "l10n" / name
        data = json.loads(path.read_text(encoding="utf-8"))
        for text in arb_strings(data):
            chars |= {ord(ch) for ch in text}
    return {c for c in chars if not (c < 0x20 or 0x7F <= c <= 0x9F)}


def unicodes_arg(codepoints: set[int]) -> str:
    parts: list[str] = []
    ordered = sorted(codepoints)
    start = previous = ordered[0]
    for codepoint in ordered[1:]:
        if codepoint == previous + 1:
            previous = codepoint
            continue
        parts.append(_range(start, previous))
        start = previous = codepoint
    parts.append(_range(start, previous))
    return ",".join(parts)


def _range(start: int, end: int) -> str:
    return f"U+{start:04X}" if start == end else f"U+{start:04X}-{end:04X}"


def find_iosevka_face(
    ttc: Path, style: str = "Regular", weight: int = 400
) -> int | None:
    collection = TTCollection(str(ttc), lazy=True)
    for index, font in enumerate(collection.fonts):
        names = {
            record.nameID: record.toUnicode()
            for record in font["name"].names
            if record.platformID == 3 and record.nameID in (1, 2, 6, 16, 17)
        }
        family = names.get(16, names.get(1))
        subfamily = names.get(17, names.get(2))
        is_upright = (font["head"].macStyle & 2) == 0
        if (
            family == "Iosevka"
            and subfamily == style
            and font["OS/2"].usWeightClass == weight
            and is_upright
        ):
            return index
    return None


def resolve_iosevka_bold(regular_ttc: Path, bold_ttc: Path | None) -> tuple[Path, int]:
    if bold_ttc is not None:
        face = find_iosevka_face(bold_ttc, style="Bold", weight=700)
        if face is None:
            raise SystemExit(f'No "Iosevka" Bold (700) face in {bold_ttc}')
        return bold_ttc, face

    face = find_iosevka_face(regular_ttc, style="Bold", weight=700)
    if face is not None:
        return regular_ttc, face

    sibling = regular_ttc.with_name("Iosevka-Bold.ttc")
    if sibling.exists():
        face = find_iosevka_face(sibling, style="Bold", weight=700)
        if face is not None:
            return sibling, face

    raise SystemExit(
        f'No "Iosevka" Bold (700) face in {regular_ttc}; pass --iosevka-bold-ttc'
    )


def subset(
    source: Path,
    output: Path,
    codepoints: set[int],
    face: int | None,
    *,
    flavor: str | None = None,
) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    command = [
        sys.executable,
        "-m",
        "fontTools.subset",
        str(source),
        f"--unicodes={unicodes_arg(codepoints)}",
        f"--output-file={output}",
    ]
    if face is not None:
        command.append(f"--font-number={face}")
    if flavor is not None:
        command.append(f"--flavor={flavor}")
    subprocess.run(command, check=True)
    print(f"  {output.name}: {output.stat().st_size / 1024:.1f} KiB")


def patch_typographic_names(path: Path, family: str, style: str) -> None:
    """Add name IDs 16/17 so every platform groups the weights as one family.

    Non-RIBBI weights keep a legacy family name of their own, which is what
    DirectWrite and the OpenType style-linking rules expect.
    """
    ribbi = style in ("Regular", "Bold")
    legacy_family = family if ribbi else f"{family} {style}"
    legacy_style = style if ribbi else "Regular"
    font = TTFont(path)
    for name_id, value in (
        (1, legacy_family),
        (2, legacy_style),
        (16, family),
        (17, style),
    ):
        font["name"].setName(value, name_id, 3, 1, 0x0409)
        font["name"].setName(value, name_id, 1, 0, 0)
    font.save(path)


def poster_non_ascii_chars(arb_file: str) -> set[int]:
    path = REPO / "lib" / "l10n" / arb_file
    data = json.loads(path.read_text(encoding="utf-8"))
    chars: set[int] = set()
    for key in POSTER_ARB_KEYS:
        value = data.get(key)
        if not isinstance(value, str):
            raise SystemExit(f"Missing poster ARB key {key!r} in {arb_file}")
        for ch in value:
            cp = ord(ch)
            if cp > 0x7F and not (0x7F <= cp <= 0x9F) and cp not in IOSEVKA_SYMBOLS:
                chars.add(cp)
    return chars


def build_share_poster_fonts(
    *,
    iosevka_regular_src: Path,
    iosevka_regular_face: int | None,
    iosevka_bold_src: Path,
    iosevka_bold_face: int | None,
    iosevka_chars: set[int],
    noto_source_fn: Callable[[str, str], Path],
) -> None:
    """Build ultra-small WOFF2 subsets and manifest for s.ssbrunner.com."""
    SHARE_FONTS.mkdir(parents=True, exist_ok=True)
    manifest_files: dict[str, dict[str, object]] = {}

    print("Share poster WOFF2 subsets:")
    for slug, weight, src, face in (
        ("regular", 400, iosevka_regular_src, iosevka_regular_face),
        ("bold", 700, iosevka_bold_src, iosevka_bold_face),
    ):
        filename = f"iosevka-{slug}-sub.{SHARE_FONT_VERSION}.woff2"
        out = SHARE_FONTS / filename
        subset(src, out, iosevka_chars, face, flavor="woff2")
        cmap = sorted(cmap_of(TTFont(str(out))))
        manifest_files[filename] = {
            "family": "SSB Iosevka",
            "weight": weight,
            "lang": None,
            "bytes": out.stat().st_size,
            "glyphCount": len(cmap),
            "codepoints": cmap,
        }

    for lang_code, noto_lang, arb_file in SHARE_CJK_LANGUAGES:
        required = poster_non_ascii_chars(arb_file)
        for slug, weight, noto_style in (
            ("regular", 400, "Regular"),
            ("bold", 700, "Bold"),
        ):
            src = noto_source_fn(noto_lang, noto_style)
            filename = f"noto-{lang_code}-{slug}.{SHARE_FONT_VERSION}.woff2"
            out = SHARE_FONTS / filename
            subset(src, out, required, face=None, flavor="woff2")
            cmap = cmap_of(TTFont(str(out)))
            missing = sorted(required - cmap)
            if missing:
                raise SystemExit(
                    f"{filename} misses: " + " ".join(f"U+{c:04X}" for c in missing)
                )
            manifest_files[filename] = {
                "family": f"SSB Noto {lang_code}",
                "weight": weight,
                "lang": lang_code,
                "bytes": out.stat().st_size,
                "glyphCount": len(cmap),
                "codepoints": sorted(cmap),
            }

    manifest = {
        "version": SHARE_FONT_VERSION,
        "posterArbKeys": list(POSTER_ARB_KEYS),
        "files": manifest_files,
    }
    SHARE_MANIFEST.write_text(
        json.dumps(manifest, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {SHARE_MANIFEST.relative_to(REPO)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--noto-dir", type=Path)
    parser.add_argument("--iosevka-ttc", type=Path)
    parser.add_argument("--iosevka-bold-ttc", type=Path)
    parser.add_argument(
        "--share-only",
        action="store_true",
        help="Rebuild only s.ssbrunner.com WOFF2 subsets from bundled Flutter fonts",
    )
    args = parser.parse_args()

    if args.share_only:
        reg_ttf = FONTS / "Iosevka-Regular-sub.ttf"
        bold_ttf = FONTS / "Iosevka-Bold-sub.ttf"
        iosevka_chars = cmap_of(TTFont(str(reg_ttf)))
        build_share_poster_fonts(
            iosevka_regular_src=reg_ttf,
            iosevka_regular_face=None,
            iosevka_bold_src=bold_ttf,
            iosevka_bold_face=None,
            iosevka_chars=iosevka_chars,
            noto_source_fn=lambda lang, style: (
                FONTS / "noto" / f"NotoSansSC-{lang}-{style}-sub.otf"
            ),
        )
        return

    if args.noto_dir is None or args.iosevka_ttc is None:
        parser.error("--noto-dir and --iosevka-ttc are required unless --share-only")

    chars = inventory()
    print(f"Inventory: {len(chars)} code points")

    noto_source = TTFont(str(args.noto_dir / "NotoSansSC-Regular.otf"))
    noto_covered = cmap_of(noto_source)
    iosevka_face = find_iosevka_face(args.iosevka_ttc, style="Regular", weight=400)
    if iosevka_face is None:
        raise SystemExit(f'No "Iosevka" Regular (400) face in {args.iosevka_ttc}')
    iosevka_source = TTCollection(str(args.iosevka_ttc), lazy=True).fonts[iosevka_face]
    iosevka_covered = cmap_of(iosevka_source)

    iosevka_bold_ttc, iosevka_bold_face = resolve_iosevka_bold(
        args.iosevka_ttc, args.iosevka_bold_ttc
    )
    iosevka_bold_source = TTCollection(str(iosevka_bold_ttc), lazy=True).fonts[
        iosevka_bold_face
    ]
    iosevka_bold_covered = cmap_of(iosevka_bold_source)

    unavailable_symbols = sorted(IOSEVKA_SYMBOLS - iosevka_covered)
    if unavailable_symbols:
        raise SystemExit(
            "Iosevka cannot render: "
            + " ".join(f"U+{c:04X}" for c in unavailable_symbols)
        )

    # Ownership rule: Iosevka keeps ASCII and the UI symbol set; everything else
    # (CJK, kana, any remaining symbol the source provides) belongs to Noto.
    iosevka_chars = ({c for c in chars if c < 0x7F} | IOSEVKA_SYMBOLS) & iosevka_covered
    if iosevka_chars - iosevka_bold_covered:
        missing_bold = sorted(iosevka_chars - iosevka_bold_covered)
        raise SystemExit(
            "Iosevka Bold cannot render: "
            + " ".join(f"U+{c:04X}" for c in missing_bold)
        )
    noto_chars = (chars | IOSEVKA_SYMBOLS) & noto_covered

    uncovered = sorted(
        c for c in chars if c not in noto_covered and c not in iosevka_covered
    )
    if uncovered:
        raise SystemExit(
            "Source fonts cannot render: " + " ".join(f"U+{c:04X}" for c in uncovered)
        )

    print("Iosevka subsets:")
    reg_out = FONTS / "Iosevka-Regular-sub.ttf"
    bold_out = FONTS / "Iosevka-Bold-sub.ttf"
    subset(args.iosevka_ttc, reg_out, iosevka_chars, iosevka_face)
    subset(iosevka_bold_ttc, bold_out, iosevka_chars, iosevka_bold_face)

    reg_cmap = cmap_of(TTFont(str(reg_out)))
    bold_cmap = cmap_of(TTFont(str(bold_out)))
    if reg_cmap != bold_cmap:
        raise SystemExit("Iosevka Regular and Bold subset cmaps differ")

    print("Noto Sans SC subsets:")
    for style, (source_name, output_name) in NOTO_WEIGHTS.items():
        output = FONTS / output_name
        subset(args.noto_dir / source_name, output, noto_chars, face=None)
        patch_typographic_names(output, "Noto Sans SC", style)

    # Verify the regenerated assets, not the sources.
    shipped = set(reg_cmap) & set(bold_cmap)
    for _, output_name in NOTO_WEIGHTS.values():
        shipped |= cmap_of(TTFont(str(FONTS / output_name)))
    missing = sorted(chars - shipped)
    if missing:
        raise SystemExit(
            "Regenerated subsets still miss: " + " ".join(f"U+{c:04X}" for c in missing)
        )
    print(f"Coverage OK: all {len(chars)} code points are in the shipped subsets")

    build_language_subsets(args.noto_dir, noto_covered, iosevka_covered)
    build_share_poster_fonts(
        iosevka_regular_src=args.iosevka_ttc,
        iosevka_regular_face=iosevka_face,
        iosevka_bold_src=iosevka_bold_ttc,
        iosevka_bold_face=iosevka_bold_face,
        iosevka_chars=iosevka_chars,
        noto_source_fn=lambda _lang, style: args.noto_dir / NOTO_WEIGHTS[style][0],
    )


def build_language_subsets(
    noto_dir: Path,
    noto_covered: set[int],
    iosevka_covered: set[int],
) -> None:
    """Write one subset per language, so en never downloads CJK at all.

    Every language file keeps the same family name (`Noto Sans SC`); the app
    loads only the file for the active locale. The shared hard-coded characters
    are included in every language, while each ARB's own characters are not.
    """
    output_dir = FONTS / "noto"
    output_dir.mkdir(parents=True, exist_ok=True)
    shared = shared_dart_chars()

    print("Per-language subsets:")
    for language, arb_files in LANGUAGE_ARBS.items():
        required = shared | arb_chars(*arb_files)
        subset_chars = required & noto_covered
        family = LANGUAGE_FAMILIES[language]
        for style, (source_name, _) in NOTO_WEIGHTS.items():
            output = output_dir / f"NotoSansSC-{language}-{style}-sub.otf"
            subset(noto_dir / source_name, output, subset_chars, face=None)
            patch_typographic_names(output, family, style)

        covered = cmap_of(
            TTFont(str(output_dir / f"NotoSansSC-{language}-Regular-sub.otf"))
        )
        covered |= iosevka_covered
        missing = sorted(required - covered)
        if missing:
            raise SystemExit(
                f"{language} subset misses: " + " ".join(f"U+{c:04X}" for c in missing)
            )
        print(f"  {language}: all {len(required)} required code points covered")


if __name__ == "__main__":
    main()
