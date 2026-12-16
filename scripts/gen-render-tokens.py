#!/usr/bin/env python3
"""Generates IvynoteKit/Sources/IvynoteKit/Render/RenderTokens.swift from spec/render/tokens.json.

Usage:
    python3 scripts/gen-render-tokens.py           # write RenderTokens.swift
    python3 scripts/gen-render-tokens.py --check   # exit 1 if RenderTokens.swift is stale
"""

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOKENS_PATH = ROOT / "spec" / "render" / "tokens.json"
STAMP_PATH = ROOT / "spec" / "render" / "VERSION"
OUT_PATH = ROOT / "IvynoteKit" / "Sources" / "IvynoteKit" / "Render" / "RenderTokens.swift"


def camel_case(name: str) -> str:
    parts = re.split(r"[-_]", name)
    return parts[0] + "".join(p.capitalize() for p in parts[1:])


def swift_string(s: str) -> str:
    escaped = s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def swift_double(v: float) -> str:
    s = f"{float(v):.6f}".rstrip("0").rstrip(".")
    if "." not in s:
        s += ".0"
    return s


def parse_hex(hex_str: str) -> tuple[int, int, int]:
    h = hex_str.lstrip("#")
    if len(h) != 6:
        raise ValueError(f"Expected 6-digit hex color, got {hex_str!r}")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def swift_rgb(hex_str: str) -> str:
    r, g, b = parse_hex(hex_str)
    return f"RenderRGB(r: {r}, g: {g}, b: {b})"


def swift_length(val) -> str:
    if isinstance(val, (int, float)):
        return f".px({swift_double(val)})"
    s = str(val).strip()
    if s.endswith("em"):
        return f".em({swift_double(float(s[:-2]))})"
    if s.endswith("vh"):
        return f".vh({swift_double(float(s[:-2]))})"
    if s.endswith("px"):
        return f".px({swift_double(float(s[:-2]))})"
    raise ValueError(f"Unsupported length token: {val!r}")


def swift_color_spec(val: str, known_tokens: set[str]) -> str:
    if val == "transparent":
        return ".transparent"
    if val.startswith("#"):
        return f".fixed({swift_rgb(val)}, alpha: 1.0)"
    if "/" in val:
        name, alpha = val.split("/", 1)
        if name not in known_tokens:
            raise ValueError(f"Unknown color token: {name!r}")
        return f".token(.{camel_case(name)}, alpha: {swift_double(float(alpha))})"
    if val not in known_tokens:
        raise ValueError(f"Unknown color token: {val!r}")
    return f".token(.{camel_case(val)}, alpha: 1.0)"


def swift_font_family(val: str) -> str:
    if val not in ("sans", "serif", "mono"):
        raise ValueError(f"Unknown font family: {val!r}")
    return f".{val}"


def swift_opt(val, fn) -> str:
    return "nil" if val is None else fn(val)


def read_stamp() -> dict[str, str]:
    """describe/commit of the ivynote the spec comes from (scripts/sync-render-spec.sh)."""
    stamp = {"describe": "unknown", "commit": "unknown"}
    if STAMP_PATH.exists():
        for line in STAMP_PATH.read_text(encoding="utf-8").splitlines():
            key, sep, value = line.partition("=")
            if sep and key in stamp and value:
                stamp[key] = value
    return stamp


def generate(tokens_bytes: bytes) -> str:
    data = json.loads(tokens_bytes.decode("utf-8"))
    stamp = read_stamp()
    sha = hashlib.sha256(tokens_bytes).hexdigest()

    version = int(data["version"])
    light_colors: dict[str, str] = data["color"]["light"]
    dark_colors: dict[str, str] = data["color"]["dark"]
    color_keys = list(light_colors.keys())
    known_tokens = set(color_keys)
    if set(dark_colors.keys()) != known_tokens:
        raise ValueError("color.light and color.dark keys do not match")

    fonts = data["font"]
    p = data["prose"]
    variants = data.get("variant", {})

    lines: list[str] = []
    a = lines.append

    a("// @generated from spec/render/tokens.json by scripts/gen-render-tokens.py — DO NOT EDIT.")
    a("// Regenerate with: make tokens")
    a("")
    a("import Foundation")
    a("")
    a("public struct RenderRGB: Equatable, Hashable, Sendable {")
    a("    public let r: UInt8")
    a("    public let g: UInt8")
    a("    public let b: UInt8")
    a("")
    a("    public init(r: UInt8, g: UInt8, b: UInt8) {")
    a("        self.r = r; self.g = g; self.b = b")
    a("    }")
    a("")
    a("    public var red: Double { Double(r) / 255.0 }")
    a("    public var green: Double { Double(g) / 255.0 }")
    a("    public var blue: Double { Double(b) / 255.0 }")
    a("}")
    a("")
    a("public struct RenderRGBA: Equatable, Hashable, Sendable {")
    a("    public let red: Double")
    a("    public let green: Double")
    a("    public let blue: Double")
    a("    public let alpha: Double")
    a("")
    a("    public init(red: Double, green: Double, blue: Double, alpha: Double) {")
    a("        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha")
    a("    }")
    a("")
    a("    public init(rgb: RenderRGB, alpha: Double = 1.0) {")
    a("        self.red = rgb.red; self.green = rgb.green; self.blue = rgb.blue; self.alpha = alpha")
    a("    }")
    a("")
    a("    public static let transparent = RenderRGBA(red: 0, green: 0, blue: 0, alpha: 0)")
    a("}")
    a("")
    a("public enum RenderColorToken: String, CaseIterable, Sendable {")
    for k in color_keys:
        cc = camel_case(k)
        if cc == k:
            a(f"    case {cc}")
        else:
            a(f"    case {cc} = {swift_string(k)}")
    a("}")
    a("")
    a("public enum RenderColorSpec: Equatable, Hashable, Sendable {")
    a("    case token(RenderColorToken, alpha: Double)")
    a("    case fixed(RenderRGB, alpha: Double)")
    a("    case transparent")
    a("")
    a("    public func resolve(in palette: RenderPalette) -> RenderRGBA {")
    a("        switch self {")
    a("        case .token(let t, let alpha):")
    a("            return RenderRGBA(rgb: palette[t], alpha: alpha)")
    a("        case .fixed(let rgb, let alpha):")
    a("            return RenderRGBA(rgb: rgb, alpha: alpha)")
    a("        case .transparent:")
    a("            return .transparent")
    a("        }")
    a("    }")
    a("}")
    a("")
    a("public struct RenderPalette: Equatable, Sendable {")
    for k in color_keys:
        a(f"    public let {camel_case(k)}: RenderRGB")
    a("")
    a("    public subscript(_ token: RenderColorToken) -> RenderRGB {")
    a("        switch token {")
    for k in color_keys:
        cc = camel_case(k)
        a(f"        case .{cc}: return {cc}")
    a("        }")
    a("    }")
    a("}")
    a("")
    a("public enum RenderLength: Equatable, Hashable, Sendable {")
    a("    case px(Double)")
    a("    case em(Double)")
    a("    case vh(Double)")
    a("")
    a("    /// Resolves this length against a reference font size (and viewport height for `vh`).")
    a("    public func resolve(fontSize: Double, viewportHeight: Double = 800.0) -> Double {")
    a("        switch self {")
    a("        case .px(let v): return v")
    a("        case .em(let v): return v * fontSize")
    a("        case .vh(let v): return (v / 100.0) * viewportHeight")
    a("        }")
    a("    }")
    a("}")
    a("")
    a("public enum RenderFontFamily: String, CaseIterable, Sendable {")
    a("    case sans")
    a("    case serif")
    a("    case mono")
    a("}")
    a("")
    a("public enum RenderTheme: String, CaseIterable, Sendable {")
    a("    case light")
    a("    case dark")
    a("}")
    a("")
    a("public enum RenderVariant: String, CaseIterable, Sendable {")
    a("    case standard")
    for vname in variants.keys():
        a(f"    case {camel_case(vname)}")
    a("}")
    a("")
    a("public enum RenderUnderlineStyle: String, Sendable {")
    a("    case solid")
    a("    case dashed")
    a("}")
    a("")
    a("public struct RenderBaseTokens: Equatable, Sendable {")
    a("    public var font: RenderFontFamily")
    a("    public var size: Double")
    a("    public var lineHeight: Double")
    a("    public var color: RenderColorSpec")
    a("}")
    a("")
    a("public struct RenderHeadingTokens: Equatable, Sendable {")
    a("    public var font: RenderFontFamily?")
    a("    public var weight: Int")
    a("    public var size: RenderLength?")
    a("    public var lineHeight: Double?")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderSpacingTokens: Equatable, Sendable {")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderListTokens: Equatable, Sendable {")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("    public var indent: Double")
    a("    public var itemGap: Double")
    a("    public var nestedBefore: Double")
    a("    public var nestedAfter: Double")
    a("    public var marker: RenderColorSpec")
    a("}")
    a("")
    a("public struct RenderTaskTokens: Equatable, Sendable {")
    a("    public var box: RenderLength")
    a("    public var boxTop: RenderLength")
    a("    public var radius: RenderLength")
    a("    public var border: Double")
    a("    public var borderColor: RenderColorSpec")
    a("    public var checked: RenderColorSpec")
    a("    public var check: RenderColorSpec")
    a("    public var gap: Double")
    a("    public var doneColor: RenderColorSpec")
    a("    public var doneStrike: Bool")
    a("}")
    a("")
    a("public struct RenderLinkTokens: Equatable, Sendable {")
    a("    public var color: RenderColorSpec")
    a("    public var underline: RenderColorSpec")
    a("    public var hoverUnderline: RenderColorSpec")
    a("    public var thickness: Double")
    a("    public var offset: Double")
    a("}")
    a("")
    a("public struct RenderWikiMissingTokens: Equatable, Sendable {")
    a("    public var color: RenderColorSpec")
    a("    public var style: RenderUnderlineStyle")
    a("}")
    a("")
    a("public struct RenderStrongTokens: Equatable, Sendable {")
    a("    public var weight: Int")
    a("}")
    a("")
    a("public struct RenderInlineCodeTokens: Equatable, Sendable {")
    a("    public var font: RenderFontFamily")
    a("    public var size: RenderLength")
    a("    public var background: RenderColorSpec")
    a("    public var radius: Double")
    a("    public var padX: Double")
    a("    public var padY: Double")
    a("}")
    a("")
    a("public struct RenderCodeBlockTokens: Equatable, Sendable {")
    a("    public var font: RenderFontFamily")
    a("    public var size: Double")
    a("    public var lineHeight: Double")
    a("    public var background: RenderColorSpec")
    a("    public var radius: Double")
    a("    public var padX: Double")
    a("    public var padY: Double")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderBlockquoteTokens: Equatable, Sendable {")
    a("    public var font: RenderFontFamily")
    a("    public var color: RenderColorSpec")
    a("    public var bar: Double")
    a("    public var barColor: RenderColorSpec")
    a("    public var padLeft: Double")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderRuleTokens: Equatable, Sendable {")
    a("    public var height: Double")
    a("    public var color: RenderColorSpec")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderImageTokens: Equatable, Sendable {")
    a("    public var radius: Double")
    a("    public var maxHeight: RenderLength")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("    public var placeholder: RenderColorSpec")
    a("    public var placeholderHeight: Double")
    a("}")
    a("")
    a("public struct RenderTableTokens: Equatable, Sendable {")
    a("    public var size: RenderLength")
    a("    public var lineHeight: Double")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("    public var padX: Double")
    a("    public var padY: Double")
    a("    public var border: Double")
    a("    public var borderColor: RenderColorSpec")
    a("    public var headWeight: Int")
    a("    public var headColor: RenderColorSpec")
    a("    public var headBackground: RenderColorSpec")
    a("}")
    a("")
    a("public struct RenderMarkTokens: Equatable, Sendable {")
    a("    public var background: RenderColorSpec")
    a("    public var radius: Double")
    a("    public var padX: Double")
    a("}")
    a("")
    a("public struct RenderFileCardTokens: Equatable, Sendable {")
    a("    public var size: Double")
    a("    public var background: RenderColorSpec")
    a("    public var color: RenderColorSpec")
    a("    public var radius: Double")
    a("    public var padX: Double")
    a("    public var padY: Double")
    a("    public var gap: Double")
    a("    public var before: RenderLength")
    a("    public var after: RenderLength")
    a("}")
    a("")
    a("public struct RenderDueStateTokens: Equatable, Sendable {")
    a("    public var color: RenderColorSpec")
    a("    public var background: RenderColorSpec")
    a("}")
    a("")
    a("public struct RenderDueTokens: Equatable, Sendable {")
    a("    public var size: RenderLength")
    a("    public var lineHeight: Double")
    a("    public var padX: Double")
    a("    public var marginLeft: Double")
    a("    public var radius: Double")
    a("    public var normal: RenderDueStateTokens")
    a("    public var today: RenderDueStateTokens")
    a("    public var over: RenderDueStateTokens")
    a("    public var `repeat`: RenderDueStateTokens")
    a("    public var done: RenderDueStateTokens")
    a("}")
    a("")
    a("public struct RenderPropertiesTokens: Equatable, Sendable {")
    a("    public var size: RenderLength")
    a("    public var background: RenderColorSpec")
    a("    public var radius: Double")
    a("    public var padX: Double")
    a("    public var padY: Double")
    a("    public var rowGap: Double")
    a("    public var keyMinWidth: RenderLength")
    a("    public var keyColor: RenderColorSpec")
    a("    public var keyGap: Double")
    a("}")
    a("")
    a("public struct RenderNoticeTokens: Equatable, Sendable {")
    a("    public var size: RenderLength")
    a("    public var color: RenderColorSpec")
    a("}")
    a("")
    a("public struct RenderProseTokens: Equatable, Sendable {")
    a("    public var base: RenderBaseTokens")
    a("    public var h1: RenderHeadingTokens")
    a("    public var h2: RenderHeadingTokens")
    a("    public var h3: RenderHeadingTokens")
    a("    public var h4: RenderHeadingTokens")
    a("    public var h5: RenderHeadingTokens")
    a("    public var h6: RenderHeadingTokens")
    a("    public var paragraph: RenderSpacingTokens")
    a("    public var list: RenderListTokens")
    a("    public var task: RenderTaskTokens")
    a("    public var link: RenderLinkTokens")
    a("    public var wikiMissing: RenderWikiMissingTokens")
    a("    public var strong: RenderStrongTokens")
    a("    public var inlineCode: RenderInlineCodeTokens")
    a("    public var codeBlock: RenderCodeBlockTokens")
    a("    public var blockquote: RenderBlockquoteTokens")
    a("    public var rule: RenderRuleTokens")
    a("    public var image: RenderImageTokens")
    a("    public var table: RenderTableTokens")
    a("    public var mark: RenderMarkTokens")
    a("    public var fileCard: RenderFileCardTokens")
    a("    public var due: RenderDueTokens")
    a("    public var properties: RenderPropertiesTokens")
    a("    public var notice: RenderNoticeTokens")
    a("    public var selection: RenderColorSpec")
    a("")
    a("    public func heading(_ level: Int) -> RenderHeadingTokens {")
    a("        switch level {")
    a("        case 1: return h1")
    a("        case 2: return h2")
    a("        case 3: return h3")
    a("        case 4: return h4")
    a("        case 5: return h5")
    a("        default: return h6")
    a("        }")
    a("    }")
    a("}")
    a("")
    a("public enum RenderTokens {")
    a(f"    public static let version: Int = {version}")
    a(f"    public static let sourceSHA256: String = {swift_string(sha)}")
    a("    /// The ivynote version (git describe) and commit the render spec comes from.")
    a(f"    public static let coreDescribe: String = {swift_string(stamp['describe'])}")
    a(f"    public static let coreCommit: String = {swift_string(stamp['commit'])}")
    a("")

    # Palettes
    for theme_name, cmap in (("light", light_colors), ("dark", dark_colors)):
        a(f"    public static let {theme_name}Palette = RenderPalette(")
        for i, k in enumerate(color_keys):
            comma = "," if i < len(color_keys) - 1 else ""
            a(f"        {camel_case(k)}: {swift_rgb(cmap[k])}{comma}")
        a("    )")
        a("")

    a("    public static func palette(for theme: RenderTheme) -> RenderPalette {")
    a("        theme == .dark ? darkPalette : lightPalette")
    a("    }")
    a("")

    # Fonts
    a("    public static let fontSans: [String] = [")
    a("        " + ", ".join(swift_string(x) for x in fonts["sans"]))
    a("    ]")
    a("    public static let fontSerif: [String] = [")
    a("        " + ", ".join(swift_string(x) for x in fonts["serif"]))
    a("    ]")
    a("    public static let fontMono: [String] = [")
    a("        " + ", ".join(swift_string(x) for x in fonts["mono"]))
    a("    ]")
    a("")
    a("    public static func fontStack(for family: RenderFontFamily) -> [String] {")
    a("        switch family {")
    a("        case .sans: return fontSans")
    a("        case .serif: return fontSerif")
    a("        case .mono: return fontMono")
    a("        }")
    a("    }")
    a("")

    # Prose
    def emit_heading(lvl: str, h: dict) -> str:
        return (
            f"RenderHeadingTokens("
            f"font: {swift_opt(h.get('font'), swift_font_family)}, "
            f"weight: {int(h['weight'])}, "
            f"size: {swift_opt(h.get('size'), swift_length)}, "
            f"lineHeight: {swift_opt(h.get('lineHeight'), swift_double)}, "
            f"before: {swift_length(h['before'])}, "
            f"after: {swift_length(h['after'])})"
        )

    b = p["base"]
    pg = p["paragraph"]
    ls = p["list"]
    tk = p["task"]
    lk = p["link"]
    wm = p["wikiMissing"]
    st = p["strong"]
    ic = p["inlineCode"]
    cb = p["codeBlock"]
    bq = p["blockquote"]
    rl = p["rule"]
    im = p["image"]
    tb = p["table"]
    mk = p["mark"]
    fc = p["fileCard"]
    du = p["due"]
    pr = p["properties"]
    nt = p["notice"]

    def emit_due_state(d: dict) -> str:
        return f"RenderDueStateTokens(color: {swift_color_spec(d['color'], known_tokens)}, background: {swift_color_spec(d['background'], known_tokens)})"

    a("    public static let prose = RenderProseTokens(")
    a(f"        base: RenderBaseTokens(font: {swift_font_family(b['font'])}, size: {swift_double(b['size'])}, lineHeight: {swift_double(b['lineHeight'])}, color: {swift_color_spec(b['color'], known_tokens)}),")
    for lvl in ["1", "2", "3", "4", "5", "6"]:
        a(f"        h{lvl}: {emit_heading(lvl, p['heading'][lvl])},")
    a(f"        paragraph: RenderSpacingTokens(before: {swift_length(pg['before'])}, after: {swift_length(pg['after'])}),")
    a(f"        list: RenderListTokens(before: {swift_length(ls['before'])}, after: {swift_length(ls['after'])}, indent: {swift_double(ls['indent'])}, itemGap: {swift_double(ls['itemGap'])}, nestedBefore: {swift_double(ls['nestedBefore'])}, nestedAfter: {swift_double(ls['nestedAfter'])}, marker: {swift_color_spec(ls['marker'], known_tokens)}),")
    a(f"        task: RenderTaskTokens(box: {swift_length(tk['box'])}, boxTop: {swift_length(tk['boxTop'])}, radius: {swift_length(tk['radius'])}, border: {swift_double(tk['border'])}, borderColor: {swift_color_spec(tk['borderColor'], known_tokens)}, checked: {swift_color_spec(tk['checked'], known_tokens)}, check: {swift_color_spec(tk['check'], known_tokens)}, gap: {swift_double(tk['gap'])}, doneColor: {swift_color_spec(tk['doneColor'], known_tokens)}, doneStrike: {'true' if tk['doneStrike'] else 'false'}),")
    a(f"        link: RenderLinkTokens(color: {swift_color_spec(lk['color'], known_tokens)}, underline: {swift_color_spec(lk['underline'], known_tokens)}, hoverUnderline: {swift_color_spec(lk['hoverUnderline'], known_tokens)}, thickness: {swift_double(lk['thickness'])}, offset: {swift_double(lk['offset'])}),")
    a(f"        wikiMissing: RenderWikiMissingTokens(color: {swift_color_spec(wm['color'], known_tokens)}, style: .{wm['style']}),")
    a(f"        strong: RenderStrongTokens(weight: {int(st['weight'])}),")
    a(f"        inlineCode: RenderInlineCodeTokens(font: {swift_font_family(ic['font'])}, size: {swift_length(ic['size'])}, background: {swift_color_spec(ic['background'], known_tokens)}, radius: {swift_double(ic['radius'])}, padX: {swift_double(ic['padX'])}, padY: {swift_double(ic['padY'])}),")
    a(f"        codeBlock: RenderCodeBlockTokens(font: {swift_font_family(cb['font'])}, size: {swift_double(cb['size'])}, lineHeight: {swift_double(cb['lineHeight'])}, background: {swift_color_spec(cb['background'], known_tokens)}, radius: {swift_double(cb['radius'])}, padX: {swift_double(cb['padX'])}, padY: {swift_double(cb['padY'])}, before: {swift_length(cb['before'])}, after: {swift_length(cb['after'])}),")
    a(f"        blockquote: RenderBlockquoteTokens(font: {swift_font_family(bq['font'])}, color: {swift_color_spec(bq['color'], known_tokens)}, bar: {swift_double(bq['bar'])}, barColor: {swift_color_spec(bq['barColor'], known_tokens)}, padLeft: {swift_double(bq['padLeft'])}, before: {swift_length(bq['before'])}, after: {swift_length(bq['after'])}),")
    a(f"        rule: RenderRuleTokens(height: {swift_double(rl['height'])}, color: {swift_color_spec(rl['color'], known_tokens)}, before: {swift_length(rl['before'])}, after: {swift_length(rl['after'])}),")
    a(f"        image: RenderImageTokens(radius: {swift_double(im['radius'])}, maxHeight: {swift_length(im['maxHeight'])}, before: {swift_length(im['before'])}, after: {swift_length(im['after'])}, placeholder: {swift_color_spec(im['placeholder'], known_tokens)}, placeholderHeight: {swift_double(im['placeholderHeight'])}),")
    a(f"        table: RenderTableTokens(size: {swift_length(tb['size'])}, lineHeight: {swift_double(tb['lineHeight'])}, before: {swift_length(tb['before'])}, after: {swift_length(tb['after'])}, padX: {swift_double(tb['padX'])}, padY: {swift_double(tb['padY'])}, border: {swift_double(tb['border'])}, borderColor: {swift_color_spec(tb['borderColor'], known_tokens)}, headWeight: {int(tb['headWeight'])}, headColor: {swift_color_spec(tb['headColor'], known_tokens)}, headBackground: {swift_color_spec(tb['headBackground'], known_tokens)}),")
    a(f"        mark: RenderMarkTokens(background: {swift_color_spec(mk['background'], known_tokens)}, radius: {swift_double(mk['radius'])}, padX: {swift_double(mk['padX'])}),")
    a(f"        fileCard: RenderFileCardTokens(size: {swift_double(fc['size'])}, background: {swift_color_spec(fc['background'], known_tokens)}, color: {swift_color_spec(fc['color'], known_tokens)}, radius: {swift_double(fc['radius'])}, padX: {swift_double(fc['padX'])}, padY: {swift_double(fc['padY'])}, gap: {swift_double(fc['gap'])}, before: {swift_length(fc['before'])}, after: {swift_length(fc['after'])}),")
    a(f"        due: RenderDueTokens(size: {swift_length(du['size'])}, lineHeight: {swift_double(du['lineHeight'])}, padX: {swift_double(du['padX'])}, marginLeft: {swift_double(du['marginLeft'])}, radius: {swift_double(du['radius'])}, normal: {emit_due_state(du['normal'])}, today: {emit_due_state(du['today'])}, over: {emit_due_state(du['over'])}, repeat: {emit_due_state(du['repeat'])}, done: {emit_due_state(du['done'])}),")
    a(f"        properties: RenderPropertiesTokens(size: {swift_length(pr['size'])}, background: {swift_color_spec(pr['background'], known_tokens)}, radius: {swift_double(pr['radius'])}, padX: {swift_double(pr['padX'])}, padY: {swift_double(pr['padY'])}, rowGap: {swift_double(pr['rowGap'])}, keyMinWidth: {swift_length(pr['keyMinWidth'])}, keyColor: {swift_color_spec(pr['keyColor'], known_tokens)}, keyGap: {swift_double(pr['keyGap'])}),")
    a(f"        notice: RenderNoticeTokens(size: {swift_length(nt['size'])}, color: {swift_color_spec(nt['color'], known_tokens)}),")
    a(f"        selection: {swift_color_spec(p['selection'], known_tokens)}")
    a("    )")
    a("")

    # Variant resolver
    a("    /// Returns prose tokens with variant overrides applied and optional user base font size.")
    a("    public static func prose(variant: RenderVariant = .standard, baseFontSize: Double? = nil) -> RenderProseTokens {")
    a("        var out = prose")
    a("        switch variant {")
    a("        case .standard:")
    a("            break")
    for vname, vdata in variants.items():
        a(f"        case .{camel_case(vname)}:")
        if "base" in vdata:
            vb = vdata["base"]
            if "font" in vb:
                a(f"            out.base.font = {swift_font_family(vb['font'])}")
            if "size" in vb:
                a(f"            out.base.size = {swift_double(vb['size'])}")
            if "lineHeight" in vb:
                a(f"            out.base.lineHeight = {swift_double(vb['lineHeight'])}")
            if "color" in vb:
                a(f"            out.base.color = {swift_color_spec(vb['color'], known_tokens)}")
        if "heading" in vdata:
            for lvl, vh in vdata["heading"].items():
                if "font" in vh:
                    a(f"            out.h{lvl}.font = {swift_font_family(vh['font'])}")
                if "weight" in vh:
                    a(f"            out.h{lvl}.weight = {int(vh['weight'])}")
                if "size" in vh:
                    a(f"            out.h{lvl}.size = {swift_length(vh['size'])}")
                if "lineHeight" in vh:
                    a(f"            out.h{lvl}.lineHeight = {swift_double(vh['lineHeight'])}")
                if "before" in vh:
                    a(f"            out.h{lvl}.before = {swift_length(vh['before'])}")
                if "after" in vh:
                    a(f"            out.h{lvl}.after = {swift_length(vh['after'])}")
        if "paragraph" in vdata:
            vp = vdata["paragraph"]
            if "before" in vp:
                a(f"            out.paragraph.before = {swift_length(vp['before'])}")
            if "after" in vp:
                a(f"            out.paragraph.after = {swift_length(vp['after'])}")
    a("        }")
    a("        if let baseFontSize {")
    a("            out.base.size = baseFontSize")
    a("        }")
    a("        return out")
    a("    }")
    a("}")
    a("")

    return "\n".join(lines)


def main() -> int:
    check = "--check" in sys.argv
    tokens_bytes = TOKENS_PATH.read_bytes()
    generated = generate(tokens_bytes)

    if check:
        if not OUT_PATH.exists():
            print(f"error: {OUT_PATH} does not exist; run `make tokens`", file=sys.stderr)
            return 1
        current = OUT_PATH.read_text(encoding="utf-8")
        if current != generated:
            print(f"error: {OUT_PATH} is out of date with {TOKENS_PATH}; run `make tokens`", file=sys.stderr)
            return 1
        print("render tokens: RenderTokens.swift is up to date")
        return 0

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    if OUT_PATH.exists() and OUT_PATH.read_text(encoding="utf-8") == generated:
        print("render tokens: RenderTokens.swift already up to date")
    else:
        OUT_PATH.write_text(generated, encoding="utf-8")
        print(f"render tokens: wrote {OUT_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
