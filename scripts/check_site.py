#!/usr/bin/env python3
"""Static checks for the moondi documentation site.

Verifies required pages and assets, relative links, per-page navigation and metadata, the favicon
data URI shape, CSS guard rules (custom scrollbars, selection policy, no rounded single-side colour
bars), the Wiring Bench wiring, and that docs/api.html lists every public mbti declaration.
"""
from __future__ import annotations

import html
import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
PAGES = ["index.html", "guide.html", "demo.html", "api.html"]
REQUIRED_ASSETS = ["assets/logo.svg", "assets/site.css", "assets/site.js", "assets/bench.js"]
CJK = re.compile(r"[\u3400-\u9fff]")
ERRORS: list[str] = []


def fail(message: str) -> None:
    ERRORS.append(message)


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def check_files() -> None:
    for page in PAGES:
        if not (DOCS / page).is_file():
            fail(f"missing page docs/{page}")
    for asset in REQUIRED_ASSETS:
        if not (DOCS / asset).is_file():
            fail(f"missing asset docs/{asset}")
    if not (DOCS / "assets" / "logo.svg").is_file():
        fail("missing docs/assets/logo.svg")


def check_page(page: str) -> None:
    path = DOCS / page
    if not path.is_file():
        return
    text = read(path)
    if '<html lang="en">' not in text:
        fail(f"{page}: missing <html lang=\"en\">")
    if 'name="viewport"' not in text:
        fail(f"{page}: missing viewport meta")
    if "assets/site.css" not in text:
        fail(f"{page}: missing site.css link")
    if 'src="assets/site.js"' not in text or 'data-engine="engine/moondi.js"' not in text:
        fail(f"{page}: missing shared site.js with engine path")
    if "brand-mark" not in text:
        fail(f"{page}: header/footer logo mark missing")
    if "https://github.com/moonbitstack/moondi" not in text:
        fail(f"{page}: missing GitHub repository entry")
    for target in ["index.html", "guide.html", "demo.html", "api.html"]:
        if f'href="{target}"' not in text:
            fail(f"{page}: missing navigation link to {target}")
    m = re.search(r'<link rel="icon" type="image/svg\+xml" href="([^"]+)"', text)
    if not m:
        fail(f"{page}: missing favicon link")
    else:
        decoded = unquote(m.group(1))
        if not decoded.startswith("data:image/svg+xml,"):
            fail(f"{page}: favicon is not an svg data URI")
        if "xmlns=" not in decoded:
            fail(f"{page}: favicon data URI lacks xmlns")
        if "xmlns='" not in decoded or 'viewBox=\'' not in decoded:
            fail(f"{page}: favicon SVG attributes must use single quotes")
        if "#" in m.group(1):
            fail(f"{page}: favicon data URI has an unescaped #")
        if "%25" in m.group(1):
            fail(f"{page}: favicon data URI is double-encoded")
        if "C97A3D" not in decoded and "c97a3d" not in decoded.lower():
            fail(f"{page}: favicon does not encode the busbar mark colours")
    if "sessionStorage" not in text:
        fail(f"{page}: theme boot script must use sessionStorage")
    if CJK.search(text):
        fail(f"{page}: contains CJK characters; the site is English-only")
    if "hreflang" in text or "lang-switch" in text or "--lang" in text:
        fail(f"{page}: language switcher is not part of this batch")
    if "CHANGE-ME" in text:
        fail(f"{page}: template placeholder CHANGE-ME remains")
    # links and assets must resolve
    for m in re.finditer(r'(?:href|src)="([^"]+)"', text):
        url = m.group(1)
        if url.startswith(("http://", "https://", "data:", "mailto:", "#")):
            continue
        if url.startswith("../engine/"):
            continue
        clean = url.split("#", 1)[0].split("?", 1)[0]
        if not clean:
            continue
        if not (DOCS / clean).exists():
            fail(f"{page}: broken relative link {url}")
    # every page carries the GitHub link inside both header and footer
    if text.count("https://github.com/moonbitstack/moondi") < 2:
        fail(f"{page}: GitHub entry should appear in header and footer")


def check_logo() -> None:
    path = DOCS / "assets" / "logo.svg"
    if not path.is_file():
        return
    text = read(path)
    if "xmlns='http://www.w3.org/2000/svg'" in text:
        fail("logo.svg should use double-quoted XML attributes outside data URIs")
    if 'xmlns="http://www.w3.org/2000/svg"' not in text:
        fail("logo.svg: missing xmlns")
    if "viewBox=" not in text:
        fail("logo.svg: missing viewBox")
    if "C" not in text or " C" not in text:
        fail("logo.svg: expected smooth cubic curves")
    if "<rect" in text and "width=\"96\"" in text:
        fail("logo.svg: avoid a boxed frame container around the mark")


def in_supports_not_webkit_block(css: str, index: int) -> bool:
    for m in re.finditer(r"@supports not selector\(::-webkit-scrollbar\)\s*\{", css):
        start = m.start()
        depth = 0
        i = m.end() - 1
        while i < len(css):
            if css[i] == "{":
                depth += 1
            elif css[i] == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        if start <= index <= i:
            return True
    return False


def check_css() -> None:
    path = DOCS / "assets" / "site.css"
    if not path.is_file():
        return
    css = read(path)
    required = [
        "user-select: none",
        "user-select: text",
        "font-variant-ligatures: no-contextual",
        "prefers-reduced-motion",
        "@media (max-width: 520px)",
        "::-webkit-scrollbar",
        "html.at-top",
        "overflow-x: clip",
    ]
    for snippet in required:
        if snippet not in css:
            fail(f"site.css: missing required rule `{snippet}`")
    for name in ("scrollbar-width", "scrollbar-color"):
        for m in re.finditer(name, css):
            if not in_supports_not_webkit_block(css, m.start()):
                fail(f"site.css: `{name}` appears outside `@supports not selector(::-webkit-scrollbar)`")
    # no single-side colour bar combined with rounded corners
    for m in re.finditer(r"\{([^{}]*)\}", css):
        body = m.group(1)
        if re.search(r"border-(?:left|top)\s*:", body) and "border-radius" in body:
            fail("site.css: border-left/top combined with border-radius in one rule")
        if "border-left:" in body and "border-top:" in body:
            fail("site.css: avoid single-side colour bars")
    if "border-left" in css:
        fail("site.css: avoid border-left colour bars (use a clipped pseudo-element)")
    # selection policy: html/body must opt out of selection, code/pre opt in
    if not re.search(r"html,\s*body\s*\{[^}]*user-select:\s*none", css, re.S):
        fail("site.css: html/body must set user-select: none")
    if not re.search(r"pre,\s*code,\s*input,\s*textarea", css):
        fail("site.css: pre/code/input/textarea must opt into text selection")


def check_js() -> None:
    site = read(DOCS / "assets" / "site.js")
    for snippet in [
        "sessionStorage",
        "scheduled",
        "Intl.DateTimeFormat",
        "hour >= 7 && hour < 19",
        "matchMedia",
        "keydown",
        "dragstart",
        "closest(\"pre\")",
        "clipboard",
        "import(new URL(path, document.baseURI).href)",
        "initHighlight",
        "initApiFilter",
    ]:
        if snippet not in site:
            fail(f"site.js: missing expected behaviour `{snippet}`")
    if "run_bench" not in site or "engine/moondi.js" not in site and "data-engine" not in site:
        fail("site.js: home live rig must call the compiled engine")
    bench = read(DOCS / "assets" / "bench.js")
    for snippet in ["run_bench", "bench_spec", "run_bench(", "renderDiagram", "renderReadouts", "wiring-svg"]:
        if snippet not in bench:
            fail(f"bench.js: missing expected behaviour `{snippet}`")
    if "hardcoded" in bench.lower():
        fail("bench.js: unexpected placeholder")


def check_demo() -> None:
    text = read(DOCS / "demo.html")
    for marker in [
        'id="wiring-svg"', 'id="run-bench"', 'id="mod-infra"', 'id="mod-auth"', 'id="mod-biz"',
        'id="fault-cycle"', 'id="fault-captive"', 'id="opt-fake"', 'id="opt-rollback"',
        'id="error-kind"', 'id="topo-chain"', 'id="values-grid"', 'id="trace-list"',
        'id="dot-out"', 'id="graph-out"', 'src="assets/bench.js"', 'data-engine="engine/moondi.js"',
    ]:
        if marker not in text:
            fail(f"demo.html: missing {marker}")


def check_api_coverage() -> None:
    api = read(DOCS / "api.html")
    api_symbols = set(re.findall(r'class="api-entry" id="[^"]+" data-symbol="([^"]+)"', api))
    expected_functions = 0
    for mbti in [
        ROOT / "src" / "pkg.generated.mbti",
        ROOT / "src" / "codegen" / "pkg.generated.mbti",
        ROOT / "src" / "laws" / "pkg.generated.mbti",
    ]:
        if not mbti.is_file():
            fail(f"missing {mbti.relative_to(ROOT)}")
            continue
        for raw in read(mbti).splitlines():
            line = raw.strip()
            symbol = None
            m = re.match(r"^pub (?:async )?fn(?:\[[^\]]*\])?\s+([A-Za-z0-9_]+(?:::[A-Za-z0-9_]+)?)", line)
            if m:
                symbol = m.group(1)
            if symbol is None:
                m = re.match(r"^pub(?:\([a-z]+\))?\s+(?:struct|enum|suberror|trait)\s+([A-Za-z0-9_]+)", line)
                if m:
                    symbol = m.group(1)
            if symbol is None:
                m = re.match(r"^pub\s+type\s+([A-Za-z0-9_]+)", line)
                if m:
                    symbol = m.group(1)
            if symbol is None:
                m = re.match(r"^pub\s+impl\s+(.+?)\s+for\s+([A-Za-z0-9_]+)", line)
                if m:
                    symbol = f"impl {m.group(1).strip()} for {m.group(2)}"
            if symbol is not None:
                expected_functions += 1
                if symbol not in api_symbols:
                    fail(f"api.html: public declaration `{symbol}` is missing")
    entries = len(re.findall(r'class="api-entry"', api))
    if entries != expected_functions:
        fail(f"api.html: {entries} entries for {expected_functions} mbti declarations")
    if "api-filter" not in api or "api-links" not in api:
        fail("api.html: missing index/filter controls")
    for marker in ["moonbitstack/moondi/cmd/di", "#di.provide", "generated_module"]:
        if marker not in api:
            fail(f"api.html: missing cmd/di documentation `{marker}`")


def check_readme() -> None:
    path = ROOT / "README.md"
    if not path.is_file():
        fail("missing README.md")
        return
    text = read(path)
    for link in [
        "https://moonbitstack.github.io/moondi/",
        "https://moonbitstack.github.io/moondi/guide.html",
        "https://moonbitstack.github.io/moondi/api.html",
        "https://mooncakes.io/docs/moonbitstack/moondi",
    ]:
        if link not in text:
            fail(f"README.md: missing top entry to {link}")
    if "docs/assets/logo.svg" not in text:
        fail("README.md: missing logo reference")
    if "CHANGE-ME" in text:
        fail("README.md: template placeholder remains")


def main() -> int:
    check_files()
    for page in PAGES:
        check_page(page)
    check_logo()
    check_css()
    check_js()
    check_demo()
    check_api_coverage()
    check_readme()
    if ERRORS:
        for error in ERRORS:
            print(f"error: {error}")
        return 1
    print("check_site: pages, assets, CSS rules, demo wiring, and API coverage are valid")
    return 0


if __name__ == "__main__":
    sys.exit(main())
