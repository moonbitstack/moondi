#!/usr/bin/env python3
"""Generate docs/api.html from each package's pkg.generated.mbti and the /// doc comments in src.

The page is deterministic (sorted entries, LF endings, no timestamps): CI reruns this script and
fails when docs/api.html differs from the committed page. The generator also asserts that every
public declaration in every mbti file appears on the page with a description.
"""
from __future__ import annotations

import html
import re
from pathlib import Path
from urllib.parse import quote

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "api.html"

FAVICON_SVG = (
    "<svg xmlns='http://www.w3.org/2000/svg' viewBox='10 10 76 76'>"
    "<g fill='none' stroke-linecap='round' stroke-linejoin='round'>"
    "<g stroke='#26857D' stroke-width='11'>"
    "<path d='M40 19 H29 C23 19 19 23 19 29 V67 C19 73 23 77 29 77 H40'/>"
    "<path d='M56 19 H67 C73 19 77 23 77 29 V67 C77 73 73 77 67 77 H56'/>"
    "</g>"
    "<g stroke='#C97A3D' stroke-width='10'>"
    "<path d='M33 48 H58'/>"
    "<path d='M51 39 L63 48 L51 57'/>"
    "</g></g></svg>"
)
FAVICON = "data:image/svg+xml," + quote(FAVICON_SVG, safe="'/:=.,")

BRAND_MARK = """<svg class="brand-mark" viewBox="0 0 96 96" aria-hidden="true">
          <g fill="none" stroke="url(#moondi-teal)" stroke-width="11" stroke-linecap="round" stroke-linejoin="round">
            <path d="M40 19 H29 C23 19 19 23 19 29 V67 C19 73 23 77 29 77 H40"/>
            <path d="M56 19 H67 C73 19 77 23 77 29 V67 C77 73 73 77 67 77 H56"/>
          </g>
          <g fill="none" stroke="url(#moondi-copper)" stroke-linecap="round" stroke-linejoin="round">
            <path d="M33 48 H58" stroke-width="10"/>
            <path d="M51 39 L63 48 L51 57" stroke-width="10"/>
          </g>
        </svg>"""

LOGO_DEFS = """<svg class="logo-defs" width="0" height="0" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient id="moondi-copper" gradientUnits="userSpaceOnUse" x1="18" y1="10" x2="78" y2="86">
        <stop offset="0" stop-color="#F7C99A"/>
        <stop offset=".45" stop-color="#D78746"/>
        <stop offset="1" stop-color="#8C4A23"/>
      </linearGradient>
      <linearGradient id="moondi-teal" gradientUnits="userSpaceOnUse" x1="14" y1="84" x2="82" y2="14">
        <stop offset="0" stop-color="#155450"/>
        <stop offset=".55" stop-color="#2F958C"/>
        <stop offset="1" stop-color="#8AD8CC"/>
      </linearGradient>
    </defs>
  </svg>"""

GITHUB_ICON = """<svg viewBox="0 0 24 24" aria-hidden="true" fill="currentColor"><path d="M12 .6C5.7.6.6 5.7.6 12c0 5 3.3 9.3 7.8 10.8.6.1.8-.3.8-.6v-2c-3.2.7-3.9-1.4-3.9-1.4-.5-1.3-1.3-1.7-1.3-1.7-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.7 1.3 3.4 1 .1-.8.4-1.3.7-1.6-2.5-.3-5.2-1.3-5.2-5.7 0-1.3.5-2.3 1.2-3.1-.1-.3-.5-1.5.1-3.1 0 0 1-.3 3.2 1.2a11 11 0 0 1 5.8 0c2.2-1.5 3.2-1.2 3.2-1.2.6 1.6.2 2.8.1 3.1.8.8 1.2 1.8 1.2 3.1 0 4.4-2.7 5.4-5.2 5.7.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6 4.6-1.5 7.8-5.8 7.8-10.8C23.4 5.7 18.3.6 12 .6z"/></svg>"""

THEME_BOOT = """<script>
      (function () {
        try {
          var m = sessionStorage.getItem("moondi:theme") || "system";
          var tone = "light";
          if (m === "light") tone = "light";
          else if (m === "dark") tone = "dark";
          else if (m === "scheduled") {
            var z = sessionStorage.getItem("moondi:tz");
            var h = +new Intl.DateTimeFormat("en-US", { timeZone: z || undefined, hour: "2-digit", hourCycle: "h23" }).format(new Date());
            tone = (h >= 7 && h < 19) ? "light" : "dark";
          } else {
            tone = matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
          }
          document.documentElement.setAttribute("data-theme", tone);
        } catch (e) {
          document.documentElement.setAttribute("data-theme", "light");
        }
      })();
    </script>"""

THEME_DIAL = """<div class="theme-dial">
          <button class="dial-toggle" type="button" aria-expanded="false" aria-controls="theme-menu" aria-label="Lighting mode">
            <span class="dial-led" aria-hidden="true"></span>
            <span class="dial-label">system</span>
          </button>
          <div class="dial-menu" id="theme-menu" role="group" aria-label="Lighting mode" hidden>
            <div class="dial-title"><span>LIGHTING CIRCUIT</span><span>4-POS</span></div>
            <div class="dial-options">
              <button class="dial-option" type="button" data-mode="system" aria-pressed="true"><b>System</b><span>follow OS</span></button>
              <button class="dial-option" type="button" data-mode="light" aria-pressed="false"><b>Light</b><span>enamel</span></button>
              <button class="dial-option" type="button" data-mode="dark" aria-pressed="false"><b>Dark</b><span>graphite</span></button>
              <button class="dial-option" type="button" data-mode="scheduled" aria-pressed="false"><b>Scheduled</b><span>07-19 light</span></button>
            </div>
            <div class="tz-row" hidden>
              <label for="tz-input">IANA timezone</label>
              <input class="tz-input" id="tz-input" type="text" value="UTC" spellcheck="false" autocomplete="off" aria-label="IANA timezone">
            </div>
            <p class="dial-hint">Manual lighting choices stay in this tab for the session; refresh follows the system again.</p>
          </div>
        </div>"""


def header():
    nav = [
        '<a class="nav-link" href="index.html">Home</a>',
        '<a class="nav-link" href="guide.html">Guide</a>',
        '<a class="nav-link" href="demo.html">Bench</a>',
        '<a class="nav-link is-active" href="api.html" aria-current="page">API</a>',
        f'<a class="nav-link nav-icon" href="https://github.com/moonbitstack/moondi" aria-label="moondi on GitHub" title="moondi on GitHub">{GITHUB_ICON}</a>',
    ]
    return f"""<a class="skip-link" href="#main">Skip to content</a>
  <header class="site-header">
    <div class="header-inner">
      <a class="brand" href="index.html" aria-label="moondi home">
        {BRAND_MARK}
        <span class="brand-text">
          <span class="brand-name">moondi</span>
          <span class="brand-sub">type-safe dependency wiring</span>
        </span>
      </a>
      <nav class="main-nav" aria-label="Main navigation">
        {"".join(nav)}
        {THEME_DIAL}
      </nav>
    </div>
  </header>"""


def footer():
    return f"""<footer class="site-footer">
    <div class="footer-bus" aria-hidden="true"></div>
    <div class="footer-inner">
      <div class="footer-brand">
        {BRAND_MARK}
        <div>
          <strong>moondi</strong>
          <span>type-safe dependency wiring for MoonBit</span>
        </div>
      </div>
      <nav class="footer-nav" aria-label="Footer navigation">
        <a href="index.html">Home</a>
        <a href="guide.html">Guide</a>
        <a href="demo.html">Wiring Bench</a>
        <a href="api.html">API reference</a>
        <a href="https://mooncakes.io/docs/moonbitstack/moondi">mooncakes</a>
        <a href="https://github.com/moonbitstack/moondi">GitHub</a>
      </nav>
      <div class="footer-meta">Apache-2.0 · moonbitstack/moondi · wasm, wasm-gc, js and native</div>
    </div>
  </footer>"""


# --------------------------------------------------------------------------- doc comments
DECL_PATTERNS = [
    (re.compile(r"^pub (?:async )?fn(?:\[[^\]]*\])?\s+([A-Za-z0-9_]+(?:::[A-Za-z0-9_]+)?)"), "fn"),
    (re.compile(r"^(?:pub(?:\([a-z]+\))?\s+)?struct\s+([A-Za-z0-9_]+)"), "type"),
    (re.compile(r"^pub(?:\([a-z]+\))?\s+enum\s+([A-Za-z0-9_]+)"), "type"),
    (re.compile(r"^pub(?:\([a-z]+\))?\s+suberror\s+([A-Za-z0-9_]+)"), "type"),
    (re.compile(r"^pub(?:\([a-z]+\))?\s+trait\s+([A-Za-z0-9_]+)"), "trait"),
    (re.compile(r"^pub\s+type\s+([A-Za-z0-9_]+)"), "type"),
    (re.compile(r"^pub\s+impl\s+(.+?)\s+for\s+([A-Za-z0-9_]+)"), "impl"),
]


def parse_docs(sources: list[Path]):
    docs: dict[str, str] = {}
    variants: dict[str, list[tuple[str, str]]] = {}
    for path in sources:
        if not path.exists():
            continue
        buf: list[str] = []
        enum_owner: str | None = None
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.rstrip()
            stripped = line.strip()
            if stripped.startswith("///"):
                text = re.sub(r"^///\|?\s?", "", stripped)
                buf.append(text)
                continue
            if stripped.startswith("#"):
                continue  # attributes sit between a doc comment and its declaration
            if not stripped:
                if not buf:
                    continue
                # blank line after a comment: keep it pending for the next declaration
                continue
            if enum_owner is not None:
                vm = re.match(r"^\s{2}([A-Z][A-Za-z0-9]*)\s*(?:\(|$)", line)
                if vm and buf:
                    text = "\n".join(x for x in buf if x).strip()
                    if text:
                        variants.setdefault(enum_owner, []).append((vm.group(1), text))
                    buf = []
                if line == "}":
                    enum_owner = None
                    buf = []
                continue
            if buf:
                text = "\n".join(buf).strip()
                buf = []
                if text:
                    for pattern, kind in DECL_PATTERNS:
                        m = pattern.match(line)
                        if not m:
                            continue
                        if kind == "impl":
                            key = f"impl:{m.group(1).strip()} for {m.group(2)}"
                        else:
                            key = m.group(1)
                        docs[key] = text
                        if kind == "type" and re.search(r"\b(?:enum|suberror)\s+" + re.escape(key) + r"\b", line) and line.rstrip().endswith("{"):
                            enum_owner = key
                        break
            elif re.match(r"^pub(?:\([a-z]+\))?\s+(?:enum|suberror)\s+[A-Za-z0-9_]+\s*\{", line):
                m = re.search(r"(?:enum|suberror)\s+([A-Za-z0-9_]+)", line)
                if m:
                    enum_owner = m.group(1)
            elif line == "}" and enum_owner is not None:
                enum_owner = None
    return docs, variants


# --------------------------------------------------------------------------- mbti parsing
KIND_LABEL = {
    "function": "function",
    "method": "method",
    "type": "type",
    "enum": "type",
    "error": "error",
    "alias": "type alias",
    "impl": "implementation",
    "trait": "trait",
}


def classify_block(block: str, section: str):
    lines = block.splitlines()
    head = lines[-1] if lines else block
    # declaration is the first line that begins with `pub`
    decl = next((ln for ln in lines if ln.startswith("pub") or re.match(r"^type\s+[A-Za-z0-9_]+", ln)), head)
    m = re.match(r"^pub (?:async )?fn(?:\[[^\]]*\])?\s+([A-Za-z0-9_]+(?:::[A-Za-z0-9_]+)?)", decl)
    if m:
        symbol = m.group(1)
        owner = symbol.split("::")[0] if "::" in symbol else None
        kind = "method" if owner else "function"
        if section == "Errors":
            kind = "function"
        return {"kind": kind, "symbol": symbol, "owner": owner, "decl": decl}
    m = re.match(r"^pub(?:\([a-z]+\))?\s+(struct|enum|suberror)\s+([A-Za-z0-9_]+)", decl)
    if m:
        kind = "error" if m.group(1) == "suberror" else "type"
        return {"kind": kind, "symbol": m.group(2), "owner": None, "decl": decl}
    m = re.match(r"^pub(?:\([a-z]+\))?\s+trait\s+([A-Za-z0-9_]+)", decl)
    if m:
        return {"kind": "trait", "symbol": m.group(1), "owner": None, "decl": decl}
    m = re.match(r"^type\s+([A-Za-z0-9_]+)", decl)
    if m:
        return {"kind": "type", "symbol": m.group(1), "owner": None, "decl": decl}
    m = re.match(r"^pub\s+type\s+([A-Za-z0-9_]+)", decl)
    if m:
        return {"kind": "alias", "symbol": m.group(1), "owner": None, "decl": decl}
    m = re.match(r"^pub\s+impl\s+(.+?)\s+for\s+([A-Za-z0-9_]+)", decl)
    if m:
        trait = m.group(1).strip()
        target = m.group(2)
        return {
            "kind": "impl",
            "symbol": f"impl {trait} for {target}",
            "owner": None,
            "decl": decl,
            "doc_key": f"impl:{trait} for {target}",
        }
    raise ValueError(f"unrecognised mbti block:/n{block}")


def parse_mbti_reliable(path: Path, package: str):
    """Line-based parser that keeps multi-line declarations and attached attributes together."""
    lines = path.read_text(encoding="utf-8").splitlines()
    entries = []
    section = "Values"
    i = 0
    while i < len(lines):
        line = lines[i].rstrip()
        stripped = line.strip()
        m = re.match(r"^// (Values|Errors|Types and methods|Type aliases|Traits)$", stripped)
        if m:
            section = m.group(1)
            i += 1
            continue
        if not stripped or stripped.startswith("//") or stripped.startswith("package ") or stripped == "import {" or stripped.startswith("#derive("):
            if stripped == "import {":
                while i < len(lines) and lines[i].strip() != "}":
                    i += 1
            i += 1
            continue
        block = [line]
        depth = line.count("{") - line.count("}")
        i += 1
        while depth > 0 and i < len(lines):
            block.append(lines[i].rstrip())
            depth += lines[i].count("{") - lines[i].count("}")
            i += 1
        # attributes precede declarations: if block starts with #, collect any further attributes and the following declaration
        text = "\n".join(block)
        if text.lstrip().startswith("#") and "pub " not in text:
            while i < len(lines):
                ln = lines[i].rstrip()
                ls = ln.strip()
                if not ls or ls.startswith("#derive("):
                    i += 1
                    continue
                block.append(ln)
                depth += ln.count("{") - ln.count("}")
                i += 1
                while depth > 0 and i < len(lines):
                    block.append(lines[i].rstrip())
                    depth += lines[i].count("{") - lines[i].count("}")
                    i += 1
                if not ls.startswith("#"):
                    break
            text = "\n".join(block)
        if not re.search(r"^pub", text, re.M):
            continue
        info = classify_block(text, section)
        info["section"] = section
        info["signature"] = text
        entries.append(info)
    return entries


PACKAGES = [
    {
        "slug": "moondi",
        "name": "moondi",
        "path": "moonbitstack/moondi",
        "mbti": ROOT / "src" / "pkg.generated.mbti",
        "sources": sorted(p for p in (ROOT / "src").glob("*.mbt") if not p.name.endswith(("_test.mbt", "_wbtest.mbt"))),
        "description": "Root package. Typed keys, lifetimes and qualifiers, modules, containers, scopes, lifecycle hooks, providers and structured errors.",
    },
    {
        "slug": "moondi-codegen",
        "name": "codegen",
        "path": "moonbitstack/moondi/codegen",
        "mbti": ROOT / "src" / "codegen" / "pkg.generated.mbti",
        "sources": sorted(p for p in (ROOT / "src" / "codegen").glob("*.mbt") if not p.name.endswith(("_test.mbt", "_wbtest.mbt"))),
        "description": "Reusable @moonast/gen.Generator library parsing #di.{module,provide,inject,decorate}, running compile-time Tarjan SCC validation, exporting DOT/Mermaid/JSON, and emitting zero-hash-lookup StaticApp structs and .mbtp proofs.",
    },
    {
        "slug": "moondi-laws",
        "name": "laws",
        "path": "moonbitstack/moondi/laws",
        "mbti": ROOT / "src" / "laws" / "pkg.generated.mbti",
        "sources": sorted(p for p in (ROOT / "src" / "laws").glob("*.mbt") if not p.name.endswith(("_test.mbt", "_wbtest.mbt"))),
        "description": "Pure proof package for the lifetime ordering and scope nesting laws checked by moon prove.",
    },
]

CMD_DI = {
    "slug": "moondi-cmd-di",
    "name": "cmd/di",
    "path": "moonbitstack/moondi/cmd/di",
    "description": "Compile-time generator executable invoked through moonx. Scans #di.provide declarations, validates the dependency graph (missing bindings, cycles, captive dependencies) and emits key values plus a generated_module() registration function.",
}


def render_doc(text: str) -> str:
    paragraphs = []
    current: list[str] = []
    bullets: list[str] = []

    def flush_para():
        nonlocal current
        if current:
            joined = " ".join(current)
            paragraphs.append(("p", joined))
            current = []

    def flush_bullets():
        nonlocal bullets
        if bullets:
            paragraphs.append(("ul", bullets))
            bullets = []

    for line in text.splitlines():
        stripped = line.strip()
        if not stripped:
            flush_para()
            flush_bullets()
            continue
        if stripped.startswith("- "):
            flush_para()
            bullets.append(stripped[2:].strip())
        else:
            flush_bullets()
            current.append(stripped)
    flush_para()
    flush_bullets()

    out = []
    for kind, value in paragraphs:
        if kind == "p":
            out.append(f"<p>{inline_html(value)}</p>")
        else:
            items = "".join(f"<li>{inline_html(item)}</li>" for item in value)
            out.append(f"<ul>{items}</ul>")
    return "\n".join(out)


def inline_html(text: str) -> str:
    parts = html.escape(text).split("`")
    out = []
    for i, part in enumerate(parts):
        if i % 2 == 1:
            out.append(f"<code>{part}</code>")
        else:
            out.append(part)
    return "".join(out)


def entry_id(pkg_slug: str, symbol: str) -> str:
    slug = re.sub(r"[^A-Za-z0-9]+", "-", symbol).strip("-")
    return f"{pkg_slug}-{slug}"


def load_packages():
    result = []
    all_symbols = []
    for spec in PACKAGES:
        docs, variants = parse_docs(spec["sources"])
        entries = parse_mbti_reliable(spec["mbti"], spec["path"])
        for entry in entries:
            key = entry.get("doc_key") or entry["symbol"]
            doc = docs.get(key, "")
            if not doc:
                # methods are documented with their full Owner::method key; free functions with name
                doc = docs.get(entry["symbol"], "")
            if not doc:
                raise SystemExit(f"missing /// doc comment for {spec['name']}::{entry['symbol']}")
            entry["doc"] = doc
            if entry["kind"] in ("type", "error"):
                entry["variants"] = variants.get(entry["symbol"], [])
            else:
                entry["variants"] = []
            entry["anchor"] = entry_id(spec["slug"], entry["symbol"])
            all_symbols.append((spec["path"], entry["symbol"]))
        # stable anchor uniqueness check
        ids = [e["anchor"] for e in entries]
        if len(ids) != len(set(ids)):
            raise SystemExit(f"duplicate API anchors in {spec['name']}")
        spec["entries"] = entries
        result.append(spec)
    # completeness: every declaration-looking public line in mbti must have an entry
    for spec in result:
        text = spec["mbti"].read_text(encoding="utf-8")
        expected = 0
        for raw in text.splitlines():
            s = raw.strip()
            if (
                re.match(r"^pub (?:async )?fn\b", s)
                or re.match(r"^pub(?:\([a-z]+\))?\s+(?:struct|enum|suberror|trait)\s+\w", s)
                or re.match(r"^pub\s+type\s+\w", s)
                or re.match(r"^pub\s+impl\s", s)
            ):
                expected += 1
        if expected != len(spec["entries"]):
            raise SystemExit(f"API coverage mismatch for {spec['name']}: {expected} declarations in mbti, {len(spec['entries'])} entries generated")
    return result


CATEGORY_ORDER = [
    ("function", "Values"),
    ("error", "Errors"),
    ("type", "Types"),
    ("trait", "Traits"),
    ("method", "Methods"),
    ("alias", "Type aliases"),
    ("impl", "Trait implementations"),
]


def render_entries(entries):
    by_kind = {k: [] for k, _ in CATEGORY_ORDER}
    for entry in entries:
        kind = entry["kind"]
        if kind == "function" and entry["owner"]:
            kind = "method"
        by_kind[kind].append(entry)
    rendered = []
    for kind, label in CATEGORY_ORDER:
        group = by_kind[kind]
        if not group:
            continue
        group.sort(key=lambda e: e["symbol"].lower())
        rendered.append(f'<div class="api-cat">{label}</div>')
        for entry in group:
            kind_cls = "k-error" if entry["kind"] == "error" else ("k-type" if entry["kind"] in ("type", "alias", "impl") else "")
            sig = html.escape(entry["signature"])
            variant_html = ""
            if entry.get("variants"):
                items = "".join(
                    f"<li><code>{html.escape(name)}</code><span>{inline_html(desc)}</span></li>"
                    for name, desc in entry["variants"]
                )
                variant_html = f'<ul class="api-variants">{items}</ul>'
            rendered.append(
                f"""<article class="api-entry" id="{entry['anchor']}" data-symbol="{html.escape(entry['symbol'], quote=True)}">
          <div class="api-entry-head">
            <span class="api-kind {kind_cls}">{KIND_LABEL[entry['kind']]}</span>
            <span class="api-name">{html.escape(entry['symbol'])}</span>
            <a class="api-anchor" href="#{entry['anchor']}" aria-label="Permalink to {html.escape(entry['symbol'], quote=True)}">#</a>
          </div>
          <pre class="api-sig"><code>{sig}</code></pre>
          <div class="api-doc">{render_doc(entry['doc'])}</div>
          {variant_html}
        </article>"""
            )
    return "\n".join(rendered)


def render_sidebar(packages):
    out = []
    for spec in packages:
        out.append(f'<div class="api-group-label">{html.escape(spec["name"])}</div>')
        items = []
        by_kind = {k: [] for k, _ in CATEGORY_ORDER}
        for entry in spec["entries"]:
            kind = entry["kind"]
            if kind == "function" and entry["owner"]:
                kind = "method"
            by_kind[kind].append(entry)
        for kind, label in CATEGORY_ORDER:
            group = sorted(by_kind[kind], key=lambda e: e["symbol"].lower())
            for entry in group:
                items.append(
                    f'<li><a href="#{entry["anchor"]}">{html.escape(entry["symbol"])}<span>{KIND_LABEL[entry["kind"]]}</span></a></li>'
                )
        out.append(f'<ul class="api-links">{"".join(items)}</ul>')
    out.append('<div class="api-group-label">cmd/di</div>')
    out.append(
        '<ul class="api-links">'
        '<li><a href="#moondi-cmd-di-invocation">invocation<span>cli</span></a></li>'
        '<li><a href="#moondi-cmd-di-di-provide">#di.provide<span>attribute</span></a></li>'
        '<li><a href="#moondi-cmd-di-generated">generated module<span>output</span></a></li>'
        '</ul>'
    )
    return "\n".join(out)


def main():
    packages = load_packages()
    entry_count = sum(len(p["entries"]) for p in packages)
    cmd_html = f"""<section class="api-package" id="pkg-cmd-di">
        <div class="api-package-head">
          <h2>cmd/di</h2>
          <span class="api-pkg-path">moonbitstack/moondi/cmd/di</span>
        </div>
        <p class="api-package-desc">{html.escape(CMD_DI['description'])}</p>
        <article class="api-command plate" id="moondi-cmd-di-invocation" data-symbol="cmd di invocation">
          <div class="api-entry-head"><span class="api-kind">executable</span><span class="api-name">Invocation</span><a class="api-anchor" href="#moondi-cmd-di-invocation">#</a></div>
          <div class="api-doc"><p>Run the generator over source files that contain <code>#di.provide</code> declarations. It is an executable package on native; pass the generator after the module path.</p></div>
          <pre class="api-sig"><code>moonx moonbitstack/moondi/cmd/di</code></pre>
        </article>
        <article class="api-command plate" id="moondi-cmd-di-di-provide" data-symbol="#di.provide">
          <div class="api-entry-head"><span class="api-kind k-type">attribute</span><span class="api-name">#di.provide</span><a class="api-anchor" href="#moondi-cmd-di-di-provide">#</a></div>
          <div class="api-doc"><p>Annotate a provider function. The generator derives the key name from <code>key</code> (defaulting to the function name), reads <code>lifetime</code> (<code>Singleton</code>, <code>Scoped</code>, or <code>Transient</code>; default <code>Scoped</code>), returns the function result as the bound type, and treats each function parameter name as a dependency edge. <code>qualifier</code> is optional.</p></div>
          <pre class="api-sig"><code>#di.provide(key="clock", lifetime="Singleton")
fn provide_clock() -&gt; Int {{ 1_700_000_000 }}</code></pre>
        </article>
        <article class="api-command plate" id="moondi-cmd-di-generated" data-symbol="generated_module">
          <div class="api-entry-head"><span class="api-kind">generated</span><span class="api-name">Generated output</span><a class="api-anchor" href="#moondi-cmd-di-generated">#</a></div>
          <div class="api-doc"><p>The generator emits one <code>pub let &lt;key&gt;_key : @moondi.Key[T]</code> per declaration and a <code>pub fn generated_module() -&gt; @moondi.Module</code> whose providers wire the captured keys in declaration order. Invalid graphs (missing dependency, circular dependency, captive dependency) fail during generation with the source file in the message.</p></div>
          <pre class="api-sig"><code>pub let clock_key : @moondi.Key[Int] = @moondi.key("clock")
pub fn generated_module() -&gt; @moondi.Module {{ ... }}</code></pre>
        </article>
      </section>"""

    package_sections = []
    for spec in packages:
        entries_html = render_entries(spec["entries"])
        package_sections.append(f"""<section class="api-package" id="pkg-{spec['slug']}">
        <div class="api-package-head">
          <h2>{html.escape(spec['name'])}</h2>
          <span class="api-pkg-path">{html.escape(spec['path'])}</span>
        </div>
        <p class="api-package-desc">{html.escape(spec['description'])}</p>
        {entries_html}
      </section>""")

    body = f"""    <div class="wrap api-layout">
      <aside class="api-index scroll" aria-label="API index">
        <div class="api-filter-wrap plate plate--rivet">
          <label class="api-filter-label" for="api-filter">Filter symbols</label>
          <input class="api-filter" id="api-filter" type="search" placeholder="Key::new, Scope::get, ..." autocomplete="off" spellcheck="false">
          <div class="api-filter-meta"><span>symbol or text</span><span id="api-count">{entry_count} / {entry_count}</span></div>
        </div>
        <div class="api-index-panel plate scroll">
          {render_sidebar(packages)}
        </div>
      </aside>
      <div class="api-main">
        <div class="api-intro">
          <span class="kicker">API reference</span>
          <h1>Every public entry</h1>
          <p class="lead">Generated from each package's <code>pkg.generated.mbti</code> and the <code>///</code> documentation in source by <code>scripts/gen_api.py</code>. {entry_count} public declarations across the container package and the proof package, plus the <code>cmd/di</code> executable.</p>
          <div class="api-pkg-bar">
            <a class="api-pkg-pill" href="#pkg-moondi">moonbitstack/moondi</a>
            <a class="api-pkg-pill" href="#pkg-moondi-codegen">moonbitstack/moondi/codegen</a>
            <a class="api-pkg-pill" href="#pkg-moondi-laws">moonbitstack/moondi/laws</a>
            <a class="api-pkg-pill" href="#pkg-cmd-di">moonbitstack/moondi/cmd/di</a>
          </div>
        </div>
        <div class="api-empty plate">No public entry matches this filter.</div>
        {"".join(package_sections)}
        {cmd_html}
      </div>
    </div>"""

    page = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#e9e3d5">
  <meta name="description" content="Complete API reference for moonbitstack/moondi, generated from pkg.generated.mbti and source documentation.">
  <title>API reference · moondi</title>
  <link rel="icon" type="image/svg+xml" href="{FAVICON}">
  {THEME_BOOT}
  <link rel="stylesheet" href="assets/site.css">
  <script src="assets/site.js" data-engine="engine/moondi.js" defer></script>
</head>
<body>
  {LOGO_DEFS}
  {header()}
  <main id="main">
{body}
  </main>
  {footer()}
</body>
</html>
"""
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(page, encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT).as_posix()} ({entry_count} public entries)")


if __name__ == "__main__":
    main()
