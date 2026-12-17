// Shared behaviour for the moondi documentation pages.
(function () {
  "use strict";

  var root = document.documentElement;
  var THEME_KEY = "moondi:theme";
  var TZ_KEY = "moondi:tz";

  function storageGet(key) {
    try { return window.sessionStorage.getItem(key); } catch (e) { return null; }
  }
  function storageSet(key, value) {
    try { window.sessionStorage.setItem(key, value); } catch (e) { /* ignore */ }
  }

  // ---------- Theme: system / light / dark / scheduled (07:00-19:00 in a chosen IANA zone) ----------
  var themeMode = storageGet(THEME_KEY) || "system";
  if (["system", "light", "dark", "scheduled"].indexOf(themeMode) < 0) themeMode = "system";
  var localZone = "UTC";
  try { localZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC"; } catch (e) { /* ignore */ }
  var themeZone = storageGet(TZ_KEY) || localZone;

  function zoneHour(zone) {
    try {
      var parts = new Intl.DateTimeFormat("en-US", {
        timeZone: zone, hour: "2-digit", hourCycle: "h23"
      }).formatToParts(new Date());
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].type === "hour") return parseInt(parts[i].value, 10);
      }
    } catch (e) { /* invalid zone */ }
    return null;
  }

  function validZone(zone) {
    try {
      new Intl.DateTimeFormat("en-US", { timeZone: zone }).format(new Date());
      return true;
    } catch (e) { return false; }
  }

  function resolveTheme() {
    if (themeMode === "light") return "light";
    if (themeMode === "dark") return "dark";
    if (themeMode === "scheduled") {
      var hour = zoneHour(themeZone);
      if (hour === null) hour = new Date().getHours();
      return hour >= 7 && hour < 19 ? "light" : "dark";
    }
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  function syncDial() {
    var dial = document.querySelector(".theme-dial");
    if (!dial) return;
    root.setAttribute("data-theme", resolveTheme());
    var label = dial.querySelector(".dial-label");
    if (label) label.textContent = themeMode;
    var tone = root.getAttribute("data-theme");
    var led = dial.querySelector(".dial-led");
    if (led) led.style.background = tone === "dark" ? "var(--copper-hi)" : "var(--amber)";
    dial.querySelectorAll(".dial-option").forEach(function (button) {
      button.setAttribute("aria-pressed", String(button.getAttribute("data-mode") === themeMode));
    });
    var tzRow = dial.querySelector(".tz-row");
    if (tzRow) tzRow.hidden = themeMode !== "scheduled";
    var tzInput = dial.querySelector(".tz-input");
    if (tzInput && document.activeElement !== tzInput) tzInput.value = themeZone;
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute("content", tone === "dark" ? "#0e1517" : "#e9e3d5");
  }

  function setMode(mode) {
    if (["system", "light", "dark", "scheduled"].indexOf(mode) < 0) return;
    themeMode = mode;
    storageSet(THEME_KEY, mode);
    syncDial();
  }

  function initTheme() {
    var dial = document.querySelector(".theme-dial");
    if (dial) {
      var toggle = dial.querySelector(".dial-toggle");
      var menu = dial.querySelector(".dial-menu");
      if (toggle && menu) {
        toggle.addEventListener("click", function (event) {
          event.stopPropagation();
          var open = menu.hidden;
          menu.hidden = !open;
          toggle.setAttribute("aria-expanded", String(open));
        });
        document.addEventListener("click", function (event) {
          if (!menu.hidden && !dial.contains(event.target)) {
            menu.hidden = true;
            toggle.setAttribute("aria-expanded", "false");
          }
        });
        document.addEventListener("keydown", function (event) {
          if (event.key === "Escape" && !menu.hidden) {
            menu.hidden = true;
            toggle.setAttribute("aria-expanded", "false");
            toggle.focus();
          }
        });
      }
      dial.querySelectorAll(".dial-option").forEach(function (button) {
        button.addEventListener("click", function () {
          setMode(button.getAttribute("data-mode"));
        });
      });
      var tzInput = dial.querySelector(".tz-input");
      if (tzInput) {
        tzInput.addEventListener("change", function () {
          var zone = tzInput.value.trim();
          if (validZone(zone)) {
            themeZone = zone;
            storageSet(TZ_KEY, zone);
            tzInput.removeAttribute("aria-invalid");
            syncDial();
          } else {
            tzInput.setAttribute("aria-invalid", "true");
          }
        });
      }
    }
    if (window.matchMedia) {
      var mq = window.matchMedia("(prefers-color-scheme: dark)");
      var onScheme = function () { if (themeMode === "system") syncDial(); };
      if (mq.addEventListener) mq.addEventListener("change", onScheme);
      else if (mq.addListener) mq.addListener(onScheme);
    }
    window.setInterval(function () { if (themeMode === "scheduled") syncDial(); }, 30000);
    syncDial();
  }

  // ---------- Scrollbar thumb visibility and keyboard guards ----------
  function markAtTop() {
    root.classList.toggle("at-top", window.scrollY <= 0);
  }

  function initGuards() {
    markAtTop();
    window.addEventListener("scroll", markAtTop, { passive: true });

    document.addEventListener("dragstart", function (event) {
      var target = event.target;
      if (target && target.closest && target.closest("img, svg, canvas, a")) {
        event.preventDefault();
      }
    }, true);

    document.addEventListener("keydown", function (event) {
      if (event.key.toLowerCase() !== "a" || !(event.ctrlKey || event.metaKey) || event.altKey) return;
      var active = document.activeElement;
      if (active && (active.tagName === "INPUT" || active.tagName === "TEXTAREA" || active.isContentEditable)) return;
      event.preventDefault();
      var selection = window.getSelection();
      if (!selection || selection.rangeCount === 0) return;
      var anchor = selection.anchorNode;
      if (!anchor) return;
      var element = anchor.nodeType === 1 ? anchor : anchor.parentElement;
      var pre = element && element.closest ? element.closest("pre") : null;
      if (pre) {
        var range = document.createRange();
        range.selectNodeContents(pre);
        selection.removeAllRanges();
        selection.addRange(range);
      }
    }, true);
  }

  // ---------- Copy buttons ----------
  function copyText(text, done) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done, function () { fallbackCopy(text, done); });
    } else {
      fallbackCopy(text, done);
    }
  }
  function fallbackCopy(text, done) {
    var area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    try { document.execCommand("copy"); } catch (e) { /* ignore */ }
    document.body.removeChild(area);
    done();
  }

  function initCopy() {
    document.querySelectorAll(".copy").forEach(function (button) {
      button.addEventListener("click", function () {
        var block = button.closest(".codeblock") || button.parentElement;
        var code = block ? block.querySelector("pre code, pre") : null;
        if (!code) return;
        var original = button.textContent;
        copyText(code.textContent, function () {
          button.textContent = "copied";
          button.classList.add("is-done");
          window.setTimeout(function () {
            button.textContent = original;
            button.classList.remove("is-done");
          }, 1400);
        });
      });
    });
  }

  // ---------- Lightweight MoonBit syntax colouring for compiled snippets ----------
  var MOONBIT_KEYWORDS = "pub|priv|fn|async|test|let|mut|const|var|struct|enum|suberror|impl|trait|type|typealias|if|else|match|for|in|while|return|raise|break|continue|guard|defer|errdefer|catch|noraise|using|derive|extern|open|where|with|as|true|false";
  var TOKEN = new RegExp(
    "(\\/\\/[^\\n]*)|(\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*')|(#[A-Za-z_][\\w.]*)|(\\b\\d[\\d_]*(?:\\.\\d+)?\\b)|(\\b(?:" + MOONBIT_KEYWORDS + ")\\b)|(\\b[A-Z][A-Za-z0-9_]*\\b)",
    "g"
  );
  function escapeHtml(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function highlightMoonBit(source) {
    var out = "";
    var last = 0;
    var match;
    TOKEN.lastIndex = 0;
    while ((match = TOKEN.exec(source)) !== null) {
      out += escapeHtml(source.slice(last, match.index));
      var cls = "tok-type";
      if (match[1]) cls = "tok-com";
      else if (match[2]) cls = "tok-str";
      else if (match[3]) cls = "tok-attr";
      else if (match[4]) cls = "tok-num";
      else if (match[5]) cls = "tok-key";
      out += '<span class="' + cls + '">' + escapeHtml(match[0]) + "</span>";
      last = TOKEN.lastIndex;
    }
    out += escapeHtml(source.slice(last));
    return out;
  }
  function initHighlight() {
    document.querySelectorAll('pre[data-lang="mbt"] code, pre[data-lang="moonbit"] code').forEach(function (code) {
      var source = code.textContent;
      if (!source) return;
      code.innerHTML = highlightMoonBit(source);
    });
  }

  // ---------- Section scroll-spy for guide and API sidebars ----------
  function initSpy() {
    var links = Array.prototype.slice.call(document.querySelectorAll(".toc-list a[href^='#'], .api-links a[href^='#']"));
    if (!links.length || !("IntersectionObserver" in window)) return;
    var byId = {};
    var targets = [];
    links.forEach(function (link) {
      var id = link.getAttribute("href").slice(1);
      var target = document.getElementById(id);
      if (target && !byId[id]) {
        byId[id] = link;
        targets.push(target);
      }
    });
    var visible = {};
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        visible[entry.target.id] = entry.isIntersecting;
      });
      var current = null;
      for (var i = 0; i < targets.length; i++) {
        if (visible[targets[i].id]) { current = targets[i].id; break; }
      }
      links.forEach(function (link) {
        link.classList.toggle("is-active", current !== null && link.getAttribute("href") === "#" + current);
      });
    }, { rootMargin: "-96px 0px -62% 0px", threshold: 0 });
    targets.forEach(function (target) { observer.observe(target); });
  }

  // ---------- API filter ----------
  function initApiFilter() {
    var input = document.getElementById("api-filter");
    if (!input) return;
    var entries = Array.prototype.slice.call(document.querySelectorAll(".api-entry"));
    var categories = Array.prototype.slice.call(document.querySelectorAll(".api-cat"));
    var packages = Array.prototype.slice.call(document.querySelectorAll(".api-package"));
    var count = document.getElementById("api-count");
    var empty = document.querySelector(".api-empty");
    function apply() {
      var query = input.value.trim().toLowerCase();
      var shown = 0;
      entries.forEach(function (entry) {
        var text = (entry.getAttribute("data-symbol") + " " + entry.textContent).toLowerCase();
        var hit = !query || text.indexOf(query) >= 0;
        entry.hidden = !hit;
        if (hit) shown++;
      });
      categories.forEach(function (category) {
        var next = category.nextElementSibling;
        var any = false;
        while (next && next.classList.contains("api-entry")) {
          if (!next.hidden) { any = true; break; }
          next = next.nextElementSibling;
        }
        category.hidden = !any;
      });
      packages.forEach(function (pkg) {
        var has = pkg.querySelector(".api-entry:not([hidden])") !== null;
        pkg.hidden = !has;
      });
      if (count) count.textContent = shown + " / " + entries.length;
      if (empty) empty.classList.toggle("is-visible", shown === 0);
    }
    input.addEventListener("input", apply);
    apply();
  }

  // ---------- Home hero live check ----------
  function loadEngine() {
    var script = document.querySelector("script[data-engine]");
    var path = script ? script.getAttribute("data-engine") : "engine/moondi.js";
    return import(new URL(path, document.baseURI).href);
  }

  function initHeroRig() {
    var rig = document.getElementById("hero-live");
    if (!rig) return;
    var badge = rig.querySelector(".rig-badge");
    var check = document.getElementById("hero-check");
    var topo = document.getElementById("hero-topo");
    var trace = document.getElementById("hero-trace");
    loadEngine().then(function (engine) {
      return engine.run_bench(7, false, false).then(function (raw) {
        var result = JSON.parse(raw);
        if (badge) {
          badge.textContent = result.check_ok ? "Live: DAG valid" : "Live: check failed";
          badge.classList.toggle("is-bad", !result.check_ok);
        }
        if (check) check.textContent = result.check_ok ? "Module::check passed \u00b7 7 bindings" : "Module::check rejected";
        if (topo) topo.textContent = result.topo.join(" \u2192 ");
        if (trace) {
          var builds = result.events.filter(function (e) { return e.indexOf("build:") === 0; }).length;
          var teardowns = result.events.filter(function (e) { return e.indexOf("teardown:") === 0; }).length;
          trace.textContent = builds + " builds \u00b7 " + teardowns + " LIFO teardowns \u00b7 1 remote build for 3 concurrent calls";
        }
      });
    }).catch(function () {
      if (badge) { badge.textContent = "Engine bundle not loaded"; badge.classList.add("is-bad"); }
      if (check) check.textContent = "Build the bench bundle (see docs workflow) to run the live check.";
    });
  }

  function ready(fn) {
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", fn);
    else fn();
  }

  ready(function () {
    initTheme();
    initGuards();
    initCopy();
    initHighlight();
    initSpy();
    initApiFilter();
    initHeroRig();
  });
})();
