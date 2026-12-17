// Wiring Bench: drives the compiled moondi engine (docs/engine/moondi.js) from the demo page.
(function () {
  "use strict";

  var SVG_NS = "http://www.w3.org/2000/svg";
  var NODE_W = 156;
  var NODE_H = 48;
  var LAYOUT = {
    config: { x: 22, y: 48 },
    db: { x: 196, y: 48 },
    guard: { x: 544, y: 48 },
    repo: { x: 370, y: 150 },
    auth: { x: 196, y: 232 },
    api: { x: 544, y: 232 },
    nonce: { x: 22, y: 344 },
    remote: { x: 370, y: 344 }
  };

  var enginePromise = null;
  function loadEngine() {
    if (!enginePromise) {
      var script = document.querySelector("script[data-engine]");
      var path = script ? script.getAttribute("data-engine") : "engine/moondi.js";
      enginePromise = import(new URL(path, document.baseURI).href);
    }
    return enginePromise;
  }

  function el(tag, attrs, text) {
    var node = document.createElementNS(SVG_NS, tag);
    if (attrs) {
      Object.keys(attrs).forEach(function (key) { node.setAttribute(key, attrs[key]); });
    }
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function roundRectPath(x, y, w, h, cut) {
    return [
      "M", x + cut, y,
      "L", x + w - cut, y,
      "L", x + w, y + cut,
      "L", x + w, y + h - cut,
      "L", x + w - cut, y + h,
      "L", x + cut, y + h,
      "L", x, y + h - cut,
      "L", x, y + cut,
      "Z"
    ].join(" ");
  }

  function anchor(node, side) {
    var pos = LAYOUT[node];
    if (side === "left") return { x: pos.x, y: pos.y + NODE_H / 2 };
    if (side === "right") return { x: pos.x + NODE_W, y: pos.y + NODE_H / 2 };
    if (side === "top") return { x: pos.x + NODE_W / 2, y: pos.y };
    return { x: pos.x + NODE_W / 2, y: pos.y + NODE_H };
  }

  function wirePath(from, to, bow) {
    var a = anchor(from, "right");
    var b = anchor(to, "left");
    if (Math.abs(a.y - b.y) < 12 && b.x < a.x) {
      // reverse horizontal edge: bow around one side
      var midY = (a.y + b.y) / 2 + (bow || 26);
      return "M " + a.x + " " + a.y + " C " + (a.x + 28) + " " + midY + ", " + (b.x - 28) + " " + midY + ", " + b.x + " " + b.y;
    }
    if (Math.abs(a.y - b.y) < 12) {
      return "M " + a.x + " " + a.y + " C " + (a.x + 18) + " " + a.y + ", " + (b.x - 18) + " " + b.y + ", " + b.x + " " + b.y;
    }
    var dx = Math.max(34, Math.abs(b.x - a.x) * 0.48);
    var cy = a.y + (b.y > a.y ? 1 : -1) * Math.max(24, Math.abs(b.y - a.y) * 0.42);
    if (b.x < a.x) {
      // backward edge (guard -> repo): leave right, curve over the top
      var topY = Math.min(a.y, b.y) - 38 - (bow || 0);
      return "M " + a.x + " " + a.y + " C " + (a.x - 18) + " " + (a.y - 8) + ", " + (b.x + 28) + " " + topY + ", " + b.x + " " + b.y;
    }
    return "M " + a.x + " " + a.y + " C " + (a.x + dx) + " " + a.y + ", " + (b.x - dx) + " " + b.y + ", " + b.x + " " + b.y;
  }

  function state() {
    function checked(id) {
      var node = document.getElementById(id);
      return !!(node && node.checked);
    }
    return {
      infra: checked("mod-infra"),
      auth: checked("mod-auth"),
      biz: checked("mod-biz"),
      cycle: checked("fault-cycle"),
      captive: checked("fault-captive"),
      fake: checked("opt-fake"),
      rollback: checked("opt-rollback")
    };
  }

  function maskOf(s) {
    return (s.infra ? 1 : 0) + (s.auth ? 2 : 0) + (s.biz ? 4 : 0) + (s.cycle ? 8 : 0) + (s.captive ? 16 : 0);
  }

  function buildEdges(spec, s) {
    var edges = [];
    spec.nodes.forEach(function (node) {
      (node.deps || []).forEach(function (dep) {
        edges.push({ from: dep, to: node.id, fault: !!node.fault });
      });
    });
    if (s.cycle) edges.push({ from: "api", to: "repo", fault: true });
    return edges;
  }

  function renderDiagram(spec, result, s) {
    var svg = document.getElementById("wiring-svg");
    if (!svg) return;
    while (svg.firstChild) svg.removeChild(svg.firstChild);

    var defs = el("defs");
    var grad = el("linearGradient", { id: "rail-grad", x1: "0", y1: "0", x2: "1", y2: "0" });
    grad.appendChild(el("stop", { offset: "0", "stop-color": "#7d421d" }));
    grad.appendChild(el("stop", { offset: ".5", "stop-color": "#d98f52" }));
    grad.appendChild(el("stop", { offset: "1", "stop-color": "#7d421d" }));
    defs.appendChild(grad);
    svg.appendChild(defs);

    for (var gx = 20; gx < 760; gx += 40) svg.appendChild(el("line", { x1: gx, y1: 0, x2: gx, y2: 430, "class": "grid-line" }));
    for (var gy = 20; gy < 430; gy += 40) svg.appendChild(el("line", { x1: 0, y1: gy, x2: 760, y2: gy, "class": "grid-line" }));
    svg.appendChild(el("line", { x1: 16, y1: 120, x2: 744, y2: 120, "class": "bus-h" }));
    svg.appendChild(el("line", { x1: 16, y1: 392, x2: 744, y2: 392, "class": "bus-h" }));

    var err = result.error || null;
    var faultNodes = {};
    var faultKeys = {};
    var missingEdges = {};
    if (err) {
      if (err.kind === "CircularDependency" && err.chain) {
        err.chain.forEach(function (label) { faultKeys[label] = true; });
      } else if (err.kind === "CaptiveDependency") {
        faultKeys[err.holder] = true;
        faultKeys[err.captive] = true;
      } else if (err.kind === "MissingBinding") {
        if (err.key && !err.key.startsWith("id:")) faultKeys[err.key] = true;
      }
    }

    var activeModules = { infra: s.infra, auth: s.auth, biz: s.biz };
    var activeNodes = {};
    spec.nodes.forEach(function (node) {
      if (node.id === "guard") {
        activeNodes[node.id] = s.captive && s.biz;
      } else {
        activeNodes[node.id] = !!activeModules[(node.module || "").toLowerCase()];
      }
      if (faultKeys[node.id]) faultNodes[node.id] = true;
    });

    var edges = buildEdges(spec, s);
    var edgeList = [];
    edges.forEach(function (edge) {
      if (edge.to === "guard" && !s.captive) return;
      if (edge.from === "guard" || edge.to === "guard") {
        if (!activeNodes.guard) return;
      }
      var live = activeNodes[edge.from] && activeNodes[edge.to];
      var fault = !!(edge.fault && s.cycle && (edge.from === "api" && edge.to === "repo") && err && err.kind === "CircularDependency");
      if (edge.to === "guard" && err && err.kind === "CaptiveDependency") fault = true;
      var missing = !live && (activeNodes[edge.from] || activeNodes[edge.to]);
      var reverse = edges.some(function (other) { return other.from === edge.to && other.to === edge.from && (edge.to !== "guard" && other.from !== "guard"); });
      edgeList.push({ edge: edge, live: live, fault: fault, missing: missing, reverse: reverse });
    });

    // Wires first so terminals sit above them.
    var wireLayer = el("g");
    edgeList.forEach(function (item, index) {
      var edge = item.edge;
      if (!LAYOUT[edge.from] || !LAYOUT[edge.to]) return;
      var bow = item.reverse ? ((edge.from === "api" && edge.to === "repo") ? -34 : 34) : 0;
      var d = wirePath(edge.from, edge.to, bow);
      var cls = "wire-base";
      if (item.fault) cls = "wire-fault";
      else if (item.missing) cls = "wire-missing";
      else if (item.live) cls = "wire-live";
      wireLayer.appendChild(el("path", { d: d, "class": cls, "data-edge": edge.from + "->" + edge.to }));
      if (item.live && !item.fault && !item.missing) {
        wireLayer.appendChild(el("path", { d: d, "class": "wire-flow" }));
      } else if (item.fault) {
        wireLayer.appendChild(el("path", { d: d, "class": "wire-fault-flow" }));
      }
    });
    svg.appendChild(wireLayer);

    var nodeLayer = el("g");
    spec.nodes.forEach(function (node) {
      if (!LAYOUT[node.id]) return;
      var pos = LAYOUT[node.id];
      var active = !!activeNodes[node.id];
      var cls = "wnode";
      if (!active) cls += " is-ghost";
      else cls += " is-active";
      if (faultNodes[node.id]) cls += " is-fault";
      if (err && err.kind === "MissingBinding" && err.key === node.id) cls += " is-missing";
      if (node.id === "guard" && !s.captive) cls += " is-ghost";

      var g = el("g", { "class": cls, "data-node": node.id, transform: "translate(" + pos.x + "," + pos.y + ")" });
      g.appendChild(el("path", { d: roundRectPath(0, 0, NODE_W, NODE_H, 8), "class": "body" }));

      // screw terminals on the left and right of each block
      g.appendChild(el("circle", { cx: 12, cy: NODE_H / 2, r: 5, "class": "wscrew" }));
      g.appendChild(el("line", { x1: 9, y1: NODE_H / 2 - 2, x2: 15, y2: NODE_H / 2 + 2, "class": "wscrew-slot" }));
      g.appendChild(el("circle", { cx: NODE_W - 12, cy: NODE_H / 2, r: 5, "class": "wscrew" }));
      g.appendChild(el("line", { x1: NODE_W - 15, y1: NODE_H / 2 + 2, x2: NODE_W - 9, y2: NODE_H / 2 - 2, "class": "wscrew-slot" }));

      g.appendChild(el("circle", { cx: 24, cy: 11, r: 3.2, "class": "led" }));
      g.appendChild(el("text", { x: 32, y: 15, "class": "wname" }, node.id));
      g.appendChild(el("text", { x: 32, y: 31, "class": "wlife" }, node.lifetime));
      g.appendChild(el("text", { x: NODE_W - 12, y: 15, "class": "wmod", "text-anchor": "end" }, (node.module || "").toUpperCase()));

      if (node.async) {
        g.appendChild(el("rect", { x: NODE_W - 44, y: NODE_H - 16, width: 34, height: 11, rx: 2, "class": "badge" }));
        g.appendChild(el("text", { x: NODE_W - 41, y: NODE_H - 7.5, "class": "badge-text" }, "ASYNC"));
      }
      if (node.id === "guard") {
        g.appendChild(el("rect", { x: 34, y: NODE_H - 14, width: 44, height: 11, rx: 2, "class": "badge" }));
        g.appendChild(el("text", { x: 37, y: NODE_H - 5.5, "class": "badge-text" }, "FAULT"));
      }
      nodeLayer.appendChild(g);
    });
    svg.appendChild(nodeLayer);
  }

  function renderReadouts(result, s) {
    var err = result.error || null;
    var events = result.events || [];
    function setLamp(id, state, label) {
      var lamp = document.getElementById(id);
      if (!lamp) return;
      lamp.classList.remove("is-ok", "is-bad", "is-idle");
      lamp.classList.add(state);
      lamp.lastChild.textContent = label;
    }

    setLamp("lamp-check", result.check_ok ? "is-ok" : "is-bad", result.check_ok ? "CHECK OK" : "CHECK FAILED");
    setLamp("lamp-run", result.run_ok ? "is-ok" : "is-bad", result.run_ok ? "SCOPE COMMITTED" : (s.rollback && result.check_ok ? "ROLLED BACK" : "SCOPE STOPPED"));

    var remoteBuilds = events.filter(function (e) { return e === "build:remote"; }).length;
    var usedRemote = events.some(function (e) { return e.indexOf("use:remote=") === 0; });
    var singleState = "is-idle", singleLabel = "SINGLEFLIGHT —";
    if (usedRemote) {
      singleState = remoteBuilds === 1 ? "is-ok" : "is-bad";
      singleLabel = remoteBuilds + (remoteBuilds === 1 ? " BUILD" : " BUILDS") + " / 3\u00d7";
    } else if (!result.check_ok) {
      singleLabel = "SINGLEFLIGHT SKIPPED";
    }
    setLamp("lamp-singleflight", singleState, singleLabel);

    var teardowns = events.filter(function (e) { return e.indexOf("teardown:") === 0 || e.indexOf("stop:") === 0; });
    var lifoState = "is-idle", lifoLabel = "LIFO TEARDOWN —";
    if (teardowns.length) {
      var expectErr = !!s.rollback;
      var allErr = teardowns.every(function (e) { return e.indexOf("(err)") >= 0; });
      var allOk = teardowns.every(function (e) { return e.indexOf("(ok)") >= 0; });
      var good = expectErr ? allErr : allOk;
      lifoState = good ? "is-ok" : "is-bad";
      lifoLabel = good ? ("LIFO " + teardowns.length + (expectErr ? " ERR" : " OK")) : "OUTCOME MISMATCH";
    }
    setLamp("lamp-lifo", lifoState, lifoLabel);

    var friendly = {
      MissingBinding: "Missing binding",
      CircularDependency: "Circular dependency",
      CaptiveDependency: "Captive dependency",
      Rollback: "Rollback",
      Error: "Error"
    };
    var box = document.getElementById("error-box");
    var kind = document.getElementById("error-kind");
    var detail = document.getElementById("error-detail");
    if (box && kind && detail) {
      if (err) {
        box.hidden = false;
        var title = friendly[err.kind] || err.kind || "Error";
        var lines = [];
        if (err.kind === "MissingBinding") {
          lines.push("key = " + err.key);
          if (err.loc) lines.push("at  = " + err.loc);
        } else if (err.kind === "CircularDependency") {
          lines.push("chain = " + (err.chain || []).join(" -> "));
          if (err.loc) lines.push("at    = " + err.loc);
        } else if (err.kind === "CaptiveDependency") {
          lines.push("holder  = " + err.holder + " (" + err.holder_life + ")");
          lines.push("captive = " + err.captive + " (" + err.captive_life + ")");
          if (err.loc) lines.push("at      = " + err.loc);
        } else if (err.kind === "Rollback") {
          lines.push(err.message || "simulated transaction failure");
          if (err.detail) lines.push(err.detail);
        } else {
          lines.push(err.message || "unknown error");
        }
        kind.textContent = title;
        detail.textContent = lines.join("\n");
      } else {
        box.hidden = true;
        kind.textContent = "";
        detail.textContent = "";
      }
    }

    var topo = document.getElementById("topo-chain");
    if (topo) {
      topo.innerHTML = "";
      var list = result.topo || [];
      if (!list.length) {
        var empty = document.createElement("span");
        empty.className = "topo-empty";
        empty.textContent = "No complete acyclic order.";
        topo.appendChild(empty);
      } else {
        list.forEach(function (label, index) {
          if (index > 0) {
            var arrow = document.createElement("span");
            arrow.className = "topo-arrow";
            arrow.textContent = "\u2192";
            topo.appendChild(arrow);
          }
          var chip = document.createElement("span");
          chip.className = "topo-chip";
          chip.textContent = label;
          topo.appendChild(chip);
        });
      }
    }

    var values = document.getElementById("values-grid");
    if (values) {
      values.innerHTML = "";
      var v = result.values;
      var rows = [];
      if (!v) {
        rows.push(["api", result.check_ok ? "(not resolved)" : "(check failed)"]);
      } else {
        rows.push(["api", v.api]);
        rows.push(["nonce", (v.nonce || []).join(", ")]);
        rows.push(["remote", (v.remote || []).join(" | ")]);
      }
      rows.forEach(function (row) {
        var div = document.createElement("div");
        div.className = "value-row";
        var b = document.createElement("b");
        b.textContent = row[0];
        var span = document.createElement("span");
        span.textContent = row[1];
        div.appendChild(b);
        div.appendChild(span);
        values.appendChild(div);
      });
    }

    var trace = document.getElementById("trace-list");
    var count = document.getElementById("trace-count");
    if (trace) {
      trace.innerHTML = "";
      if (!events.length) {
        var li = document.createElement("li");
        li.className = "trace-empty";
        li.textContent = "No scope was opened: Module::check rejected the wiring.";
        trace.appendChild(li);
      } else {
        events.forEach(function (raw, index) {
          var parts = raw.split(":");
          var phase = parts[0];
          var message = raw.slice(phase.length + 1);
          var li = document.createElement("li");
          var cls = "t-" + phase;
          if (message.indexOf("(err)") >= 0) cls += " t-err";
          else cls += " t-ok";
          li.className = cls;
          var seq = document.createElement("span");
          seq.className = "seq";
          seq.textContent = String(index + 1).padStart(2, "0");
          var ph = document.createElement("span");
          ph.className = "phase";
          ph.textContent = phase;
          var msg = document.createElement("span");
          msg.className = "msg";
          msg.textContent = message;
          li.appendChild(seq);
          li.appendChild(ph);
          li.appendChild(msg);
          trace.appendChild(li);
        });
      }
      if (count) count.textContent = events.length + (events.length === 1 ? " event" : " events");
    }

    var dotOut = document.getElementById("dot-out");
    if (dotOut) dotOut.textContent = result.dot || "";
    var graphOut = document.getElementById("graph-out");
    if (graphOut) graphOut.textContent = result.graph ? JSON.stringify(result.graph, null, 2) : "null";

    var status = document.getElementById("bench-status");
    if (status) {
      var text = "";
      var tone = "";
      if (!result.check_ok) { text = (err && (friendly[err.kind] || err.kind)) || "Rejected"; tone = "is-bad"; }
      else if (!result.run_ok && err && err.kind === "Rollback") { text = "Rollback simulated"; tone = "is-bad"; }
      else if (!result.run_ok) { text = (err && (friendly[err.kind] || err.kind)) || "Run failed"; tone = "is-bad"; }
      else { text = "Graph valid \u00b7 scope committed"; tone = "is-ok"; }
      status.textContent = text;
      status.classList.remove("is-bad", "is-ok");
      if (tone) status.classList.add(tone);
    }
  }

  function ready(fn) {
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", fn);
    else fn();
  }

  ready(function () {
    var runButton = document.getElementById("run-bench");
    if (!runButton) return;
    var spec = null;
    var token = 0;

    function run() {
      var current = state();
      var mine = ++token;
      runButton.disabled = true;
      runButton.textContent = "Running...";
      var status = document.getElementById("bench-status");
      if (status) {
        status.textContent = "Compiling scope...";
        status.classList.remove("is-ok", "is-bad");
      }
      loadEngine().then(function (engine) {
        if (!spec) {
          spec = JSON.parse(engine.bench_spec());
        }
        return engine.run_bench(maskOf(current), current.rollback, current.fake).then(function (raw) {
          if (mine !== token) return;
          var result = JSON.parse(raw);
          renderDiagram(spec, result, current);
          renderReadouts(result, current);
        });
      }).catch(function (error) {
        if (mine !== token) return;
        var statusNode = document.getElementById("bench-status");
        if (statusNode) {
          statusNode.textContent = "Engine unavailable: build src/examples/browser for js";
          statusNode.classList.add("is-bad");
        }
        var box = document.getElementById("error-box");
        var kind = document.getElementById("error-kind");
        var detail = document.getElementById("error-detail");
        if (box && kind && detail) {
          box.hidden = false;
          kind.textContent = "Engine not loaded";
          detail.textContent = String(error && error.message ? error.message : error);
        }
      }).finally(function () {
        if (mine !== token) return;
        runButton.disabled = false;
        runButton.textContent = "Run bench";
      });
    }

    runButton.addEventListener("click", run);
    document.querySelectorAll(".patch-panel input[type='checkbox']").forEach(function (input) {
      input.addEventListener("change", run);
    });
    run();
  });
})();
