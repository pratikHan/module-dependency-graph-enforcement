import Foundation
import StrataCore
import StrataRules

/// A self-contained, interactive HTML report of the module graph (FR-21).
///
/// One file, no network: styles, script and data are inline. The layout is computed here
/// (`GraphLayout`), so the page only draws and handles interaction: pan and zoom, find a
/// module, click it for its metrics, dependencies, dependents and violations, and show
/// only the problems.
public struct HTMLExporter: Sendable {
    public init() {}

    public func render(_ document: GraphDocument) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Default encoding escapes "/", so "</script>" can't appear inside the data.
        let json = String(decoding: try! encoder.encode(Payload(document)), as: UTF8.self)
        return Self.template
            .replacingOccurrences(of: "__TITLE__", with: escapeHTML(document.title))
            .replacingOccurrences(of: "__DATA__", with: json)
    }

    func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Data for the page

    struct Payload: Encodable {
        var title: String
        var generator = "Strata \(Strata.version)"
        var width: Double
        var height: Double
        var nodeHeight = GraphLayout.nodeHeight
        var layers: [String]
        var nodes: [Node]
        var edges: [Edge]
        var summary: Summary

        init(_ document: GraphDocument) {
            let layout = GraphLayout(document.graph)
            let metrics = Dictionary(uniqueKeysWithValues: document.graph.metrics().map { ($0.module, $0) })
            let cycles = document.modulesInCycles
            title = document.title
            width = layout.width
            height = layout.height
            layers = document.layers
            nodes = document.graph.modules.map { module in
                let position = layout.nodes[module.name]!
                let m = metrics[module.name]!
                return Node(
                    id: module.name, kind: module.kind.rawValue, origin: module.origin.rawValue,
                    layer: document.layerOfModule[module.name], groups: document.groupsOfModule[module.name] ?? [],
                    path: module.path, x: position.x, y: position.y, w: position.width, inCycle: cycles.contains(module.name),
                    metrics: Metrics(fanIn: m.fanIn, fanOut: m.fanOut, instability: m.instability, depth: m.depth,
                                     transitive: m.transitiveDependencyCount, impact: m.rebuildImpact)
                )
            }
            edges = document.graph.dependencies.map { dependency in
                Edge(
                    from: dependency.from, to: dependency.to,
                    via: layout.waypoints[GraphLayout.key(from: dependency.from, to: dependency.to)] ?? [],
                    evidence: document.evidence(of: dependency).rawValue,
                    verdict: document.verdict(of: dependency).rawValue,
                    locations: dependency.importLocations.map(\.description),
                    violations: document.violations(from: dependency.from, to: dependency.to).map {
                        EdgeViolation(rule: $0.ruleID, severity: $0.severity.rawValue, reason: $0.reason)
                    }
                )
            }
            summary = Summary(
                modules: document.graph.modules.filter(\.isFirstParty).count,
                dependencies: document.graph.dependencies.count,
                errors: document.violations.filter { $0.severity == .error }.count,
                warnings: document.violations.filter { $0.severity == .warning }.count,
                notShown: document.hiddenViolationCount
            )
        }
    }

    struct Node: Encodable {
        var id: String
        var kind: String
        var origin: String
        var layer: Int?
        var groups: [String]
        var path: String?
        var x: Double
        var y: Double
        var w: Double
        var inCycle: Bool
        var metrics: Metrics
    }

    struct Metrics: Encodable {
        var fanIn: Int
        var fanOut: Int
        var instability: Double?
        var depth: Int
        var transitive: Int
        var impact: Int
    }

    struct Edge: Encodable {
        var from: String
        var to: String
        /// Waypoints for edges that skip rows (see `GraphLayout`).
        var via: [GraphLayout.Point]
        var evidence: String
        var verdict: String
        var locations: [String]
        var violations: [EdgeViolation]
    }

    struct EdgeViolation: Encodable {
        var rule: String
        var severity: String
        var reason: String
    }

    struct Summary: Encodable {
        var modules: Int
        var dependencies: Int
        var errors: Int
        var warnings: Int
        /// Violations on modules that aren't drawn.
        var notShown: Int
    }

    // MARK: - Page

    static let template = #"""
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>__TITLE__ · Strata</title>
    <style>
    :root {
      --bg: #f8fafc; --panel: #ffffff; --text: #0f172a; --muted: #64748b; --border: #e2e8f0;
      --node: #ffffff; --node-border: #94a3b8; --external: #f1f5f9; --selected: #2563eb;
      --edge-fine: #94a3b8; --edge-error: #dc2626; --edge-warning: #d97706; --edge-cycle: #7c3aed;
      --layer-0: #dbeafe; --layer-1: #dcfce7; --layer-2: #fef3c7; --layer-3: #fce7f3;
      --layer-4: #ede9fe; --layer-5: #cffafe; --layer-6: #ffedd5; --layer-7: #e2e8f0;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b1120; --panel: #111827; --text: #e5e7eb; --muted: #94a3b8; --border: #1f2937;
        --node: #1f2937; --node-border: #475569; --external: #0f172a; --selected: #60a5fa;
        --edge-fine: #64748b; --edge-error: #f87171; --edge-warning: #fbbf24; --edge-cycle: #a78bfa;
        --layer-0: #1e3a5f; --layer-1: #14532d; --layer-2: #713f12; --layer-3: #831843;
        --layer-4: #4c1d95; --layer-5: #164e63; --layer-6: #7c2d12; --layer-7: #334155;
      }
    }
    * { box-sizing: border-box; }
    html, body { margin: 0; height: 100%; }
    body { background: var(--bg); color: var(--text); font: 13px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
           display: grid; grid-template-rows: auto 1fr auto; grid-template-columns: minmax(0, 1fr); }
    header { display: flex; flex-wrap: wrap; gap: 8px 16px; align-items: center; padding: 10px 16px;
             background: var(--panel); border-bottom: 1px solid var(--border); }
    h1 { font-size: 15px; margin: 0; }
    .summary { color: var(--muted); }
    .summary .errors { color: var(--edge-error); font-weight: 600; }
    .summary .warnings { color: var(--edge-warning); font-weight: 600; }
    .summary .not-shown { text-decoration: underline dotted; cursor: help; }
    .controls { display: flex; gap: 8px; align-items: center; margin-left: auto; flex-wrap: wrap; }
    input[type=search] { font: inherit; padding: 5px 8px; border: 1px solid var(--border); border-radius: 6px;
                         background: var(--bg); color: var(--text); width: 200px; max-width: 50vw; }
    button { font: inherit; padding: 4px 10px; border: 1px solid var(--border); border-radius: 6px;
             background: var(--bg); color: var(--text); cursor: pointer; }
    main { position: relative; overflow: hidden; min-height: 0; }
    svg { width: 100%; height: 100%; display: block; cursor: grab; touch-action: none; }
    svg.panning { cursor: grabbing; }
    .node rect { fill: var(--node); stroke: var(--node-border); stroke-width: 1; rx: 8; }
    .node.external rect { fill: var(--external); stroke-dasharray: 4 3; }
    .node.cycle rect { stroke: var(--edge-cycle); stroke-width: 2; }
    .node text { fill: var(--text); font-size: 13px; text-anchor: middle; dominant-baseline: central; pointer-events: none; }
    .node { cursor: pointer; }
    .node:focus { outline: none; }
    .node:focus rect, .node.selected rect { stroke: var(--selected); stroke-width: 2.5; }
    .node.match rect { stroke: var(--selected); stroke-width: 2; }
    .edge { fill: none; stroke-width: 1.3; }
    .edge.fine { stroke: var(--edge-fine); }
    .edge.error { stroke: var(--edge-error); stroke-width: 2.2; }
    .edge.warning { stroke: var(--edge-warning); stroke-width: 2; }
    .edge.cycle { stroke: var(--edge-cycle); stroke-width: 2.2; }
    .edge.importedOnly { stroke-dasharray: 7 4; }
    .edge.declaredOnly { stroke-dasharray: 2 4; }
    .marker-fine { fill: var(--edge-fine); } .marker-error { fill: var(--edge-error); }
    .marker-warning { fill: var(--edge-warning); } .marker-cycle { fill: var(--edge-cycle); }
    .dim { opacity: 0.12; }
    .hidden { display: none; }
    aside { position: absolute; top: 12px; right: 12px; width: 320px; max-width: calc(100% - 24px); max-height: calc(100% - 24px);
            overflow: auto; background: var(--panel); border: 1px solid var(--border); border-radius: 10px; padding: 12px 14px;
            box-shadow: 0 6px 24px rgba(0,0,0,.12); }
    aside h2 { font-size: 15px; margin: 0 0 2px; word-break: break-all; }
    aside h3 { font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: var(--muted); margin: 14px 0 6px; }
    aside .meta { color: var(--muted); }
    aside table { border-collapse: collapse; width: 100%; }
    aside td { padding: 2px 0; } aside td:last-child { text-align: right; font-variant-numeric: tabular-nums; }
    aside ul { list-style: none; margin: 0; padding: 0; }
    aside li { padding: 4px 0; border-top: 1px solid var(--border); }
    aside li:first-child { border-top: none; }
    aside a { color: var(--selected); cursor: pointer; text-decoration: none; }
    aside .reason { color: var(--muted); font-size: 12px; }
    aside .error { color: var(--edge-error); } aside .warning { color: var(--edge-warning); }
    .badge { font-size: 11px; color: var(--muted); border: 1px solid var(--border); border-radius: 4px; padding: 0 4px; margin-left: 4px; }
    .close { float: right; border: none; background: none; font-size: 18px; line-height: 1; padding: 0 2px; color: var(--muted); }
    footer { display: flex; flex-wrap: wrap; gap: 6px 16px; padding: 8px 16px; background: var(--panel);
             border-top: 1px solid var(--border); color: var(--muted); font-size: 12px; align-items: center; }
    .legend-item { display: inline-flex; align-items: center; gap: 6px; }
    .swatch { width: 12px; height: 12px; border-radius: 3px; display: inline-block; border: 1px solid var(--node-border); }
    @media (max-width: 600px) {
      header { padding: 8px 12px; }
      .controls { margin-left: 0; width: 100%; }
      input[type=search] { flex: 1 1 100%; width: auto; max-width: none; min-width: 0; }
      aside { top: auto; bottom: 8px; right: 8px; left: 8px; width: auto; max-height: 55%; }
    }
    </style>
    </head>
    <body>
    <header>
      <h1 id="title"></h1>
      <div class="summary" id="summary"></div>
      <div class="controls">
        <input type="search" id="search" placeholder="Find a module…" aria-label="Find a module">
        <label><input type="checkbox" id="problems"> Problems only</label>
        <button id="zoom-in" aria-label="Zoom in">+</button>
        <button id="zoom-out" aria-label="Zoom out">−</button>
        <button id="fit">Fit</button>
      </div>
    </header>
    <main>
      <svg id="graph" role="img" aria-label="Module dependency graph">
        <defs id="defs"></defs>
        <g id="viewport"><g id="edges"></g><g id="nodes"></g></g>
      </svg>
      <aside id="details" hidden></aside>
    </main>
    <footer id="legend"></footer>
    <script type="application/json" id="strata-data">__DATA__</script>
    <script>
    (() => {
      "use strict";
      const data = JSON.parse(document.getElementById("strata-data").textContent);
      const SVG = "http://www.w3.org/2000/svg";
      const svg = document.getElementById("graph");
      const viewport = document.getElementById("viewport");
      const byId = new Map(data.nodes.map(n => [n.id, n]));
      const outgoing = new Map(), incoming = new Map();
      data.nodes.forEach(n => { outgoing.set(n.id, []); incoming.set(n.id, []); });
      data.edges.forEach(e => { outgoing.get(e.from).push(e); incoming.get(e.to).push(e); });

      function el(name, attributes = {}, parent) {
        const element = document.createElementNS(SVG, name);
        for (const [key, value] of Object.entries(attributes)) element.setAttribute(key, value);
        if (parent) parent.appendChild(element);
        return element;
      }
      function html(name, text, className) {
        const element = document.createElement(name);
        if (text !== undefined) element.textContent = text;
        if (className) element.className = className;
        return element;
      }

      // Header and legend
      document.getElementById("title").textContent = data.title;
      const summary = document.getElementById("summary");
      summary.append(`${data.summary.modules} modules · ${data.summary.dependencies} dependencies`);
      const count = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
      if (data.summary.errors) { summary.append(" · "); summary.append(html("span", count(data.summary.errors, "error"), "errors")); }
      if (data.summary.warnings) { summary.append(" · "); summary.append(html("span", count(data.summary.warnings, "warning"), "warnings")); }
      if (data.summary.notShown) {
        summary.append(" · ");
        const more = html("span", `${count(data.summary.notShown, "more violation")} on modules not shown`, "not-shown");
        more.title = "Run strata check for every violation, or strata graph --system --external to draw every module.";
        summary.append(more);
      }
      const legend = document.getElementById("legend");
      data.layers.forEach((layer, index) => {
        const item = html("span", undefined, "legend-item");
        const swatch = html("span", undefined, "swatch");
        swatch.style.background = `var(--layer-${index % 8})`;
        item.append(swatch, layer);
        legend.append(item);
      });
      [["—", "declared and imported"], ["– –", "imported, not declared"], ["···", "declared, not imported"]].forEach(([line, label]) => {
        legend.append(html("span", `${line} ${label}`, "legend-item"));
      });
      [["error", "error"], ["warning", "warning"], ["cycle", "cycle"]].forEach(([kind, label]) => {
        const item = html("span", undefined, "legend-item");
        const swatch = html("span", undefined, "swatch");
        swatch.style.background = `var(--edge-${kind})`;
        item.append(swatch, label);
        legend.append(item);
      });
      legend.append(html("span", data.generator, "legend-item"));

      // Arrowheads, one per color
      const defs = document.getElementById("defs");
      ["fine", "error", "warning", "cycle"].forEach(verdict => {
        const marker = el("marker", { id: `arrow-${verdict}`, viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 7, markerHeight: 7, orient: "auto-start-reverse" }, defs);
        el("path", { d: "M0,0 L10,5 L0,10 z", class: `marker-${verdict}` }, marker);
      });

      const h = data.nodeHeight;

      // Edges: down the page as curves through their waypoints; bows for edges within a row (cycles)
      const edgeElements = new Map();
      data.edges.forEach(e => {
        const a = byId.get(e.from), b = byId.get(e.to);
        let d;
        if (b.y > a.y + 1) {
          const points = [{ x: a.x, y: a.y + h / 2 }, ...e.via, { x: b.x, y: b.y - h / 2 - 2 }];
          d = `M${points[0].x},${points[0].y}`;
          for (let i = 1; i < points.length; i++) {
            const p = points[i - 1], q = points[i], mid = (p.y + q.y) / 2;
            d += ` C${p.x},${mid} ${q.x},${mid} ${q.x},${q.y}`;
          }
        } else {
          const bow = Math.abs(b.x - a.x) / 3 + 40, up = b.y < a.y - 1;
          const y1 = up ? a.y - h / 2 : a.y + h / 2, y2 = up ? b.y + h / 2 + 2 : b.y + h / 2 + 2;
          const control = up ? Math.min(y1, y2) - bow : Math.max(y1, y2) + bow;
          d = `M${a.x},${y1} C${a.x},${control} ${b.x},${control} ${b.x},${y2}`;
        }
        const path = el("path", { d, class: `edge ${e.verdict} ${e.evidence}`, "marker-end": `url(#arrow-${e.verdict})` }, document.getElementById("edges"));
        const tip = [`${e.from} → ${e.to}`, ...e.violations.map(v => `${v.rule}: ${v.reason}`), ...e.locations];
        el("title", {}, path).textContent = tip.join("\n");
        edgeElements.set(e, path);
      });

      // Nodes
      const nodeElements = new Map();
      data.nodes.forEach(n => {
        const classes = ["node"];
        if (n.origin !== "firstParty") classes.push("external");
        if (n.inCycle) classes.push("cycle");
        const g = el("g", { class: classes.join(" "), tabindex: 0, role: "button", "aria-label": n.id }, document.getElementById("nodes"));
        const rect = el("rect", { x: n.x - n.w / 2, y: n.y - h / 2, width: n.w, height: h }, g);
        if (n.layer !== null && n.layer !== undefined && n.origin === "firstParty") rect.style.fill = `var(--layer-${n.layer % 8})`;
        el("text", { x: n.x, y: n.y }, g).textContent = n.id;
        g.addEventListener("click", event => { event.stopPropagation(); select(n.id); });
        g.addEventListener("keydown", event => { if (event.key === "Enter" || event.key === " ") { event.preventDefault(); select(n.id); } });
        nodeElements.set(n.id, g);
      });

      // Pan and zoom
      let view = { x: 0, y: 0, scale: 1 };
      function apply() { viewport.setAttribute("transform", `translate(${view.x},${view.y}) scale(${view.scale})`); }
      function fit() {
        const box = svg.getBoundingClientRect();
        const scale = Math.min(box.width / data.width, box.height / data.height, 1.5) || 1;
        view = { scale, x: (box.width - data.width * scale) / 2, y: (box.height - data.height * scale) / 2 };
        apply();
      }
      function zoom(factor, cx, cy) {
        const box = svg.getBoundingClientRect();
        if (cx === undefined) { cx = box.width / 2; cy = box.height / 2; }
        const scale = Math.max(0.1, Math.min(4, view.scale * factor));
        view.x = cx - (cx - view.x) * (scale / view.scale);
        view.y = cy - (cy - view.y) * (scale / view.scale);
        view.scale = scale;
        apply();
      }
      function center(id) {
        const n = byId.get(id), box = svg.getBoundingClientRect();
        view.scale = Math.max(view.scale, 0.8);
        view.x = box.width / 2 - n.x * view.scale;
        view.y = box.height / 2 - n.y * view.scale;
        apply();
      }
      svg.addEventListener("wheel", event => {
        event.preventDefault();
        const box = svg.getBoundingClientRect();
        zoom(Math.exp(-event.deltaY * 0.0015), event.clientX - box.left, event.clientY - box.top);
      }, { passive: false });
      let drag = null;
      svg.addEventListener("pointerdown", event => {
        if (event.target.closest(".node")) return;
        drag = { x: event.clientX, y: event.clientY, view: { ...view }, moved: false };
        svg.setPointerCapture(event.pointerId);
        svg.classList.add("panning");
      });
      svg.addEventListener("pointermove", event => {
        if (!drag) return;
        const dx = event.clientX - drag.x, dy = event.clientY - drag.y;
        if (Math.abs(dx) + Math.abs(dy) > 3) drag.moved = true;
        view.x = drag.view.x + dx; view.y = drag.view.y + dy; apply();
      });
      svg.addEventListener("pointerup", () => {
        if (drag && !drag.moved) clear();
        drag = null; svg.classList.remove("panning");
      });
      document.getElementById("zoom-in").onclick = () => zoom(1.25);
      document.getElementById("zoom-out").onclick = () => zoom(0.8);
      document.getElementById("fit").onclick = fit;
      window.addEventListener("resize", fit);

      // Highlighting: a selected module with its neighbors, search matches, or problems only
      let selected = null;
      const problemsOnly = document.getElementById("problems");
      const search = document.getElementById("search");
      function refresh() {
        const query = search.value.trim().toLowerCase();
        const matches = new Set(query ? data.nodes.filter(n => n.id.toLowerCase().includes(query)).map(n => n.id) : []);
        let focus = null;
        if (selected) {
          focus = new Set([selected]);
          outgoing.get(selected).forEach(e => focus.add(e.to));
          incoming.get(selected).forEach(e => focus.add(e.from));
        } else if (query) {
          focus = new Set(matches);
        }
        data.edges.forEach(e => {
          const path = edgeElements.get(e);
          // What the rules flagged, not raw evidence: an embedded app extension isn't a problem.
          const problem = e.verdict !== "fine";
          path.classList.toggle("hidden", problemsOnly.checked && !problem);
          const related = selected ? (e.from === selected || e.to === selected) : focus ? (focus.has(e.from) || focus.has(e.to)) : true;
          path.classList.toggle("dim", !related);
        });
        data.nodes.forEach(n => {
          const g = nodeElements.get(n.id);
          g.classList.toggle("selected", n.id === selected);
          g.classList.toggle("match", matches.has(n.id) && n.id !== selected);
          let visible = !focus || focus.has(n.id);
          if (problemsOnly.checked && !focus) {
            visible = [...outgoing.get(n.id), ...incoming.get(n.id)].some(e => e.verdict !== "fine");
          }
          g.classList.toggle("dim", !visible);
        });
      }
      search.addEventListener("input", () => { selected = null; hideDetails(); refresh(); });
      search.addEventListener("keydown", event => {
        if (event.key !== "Enter") return;
        const query = search.value.trim().toLowerCase();
        const exact = data.nodes.find(n => n.id.toLowerCase() === query);
        const first = exact || data.nodes.find(n => n.id.toLowerCase().includes(query));
        if (first) { select(first.id); center(first.id); }
      });
      problemsOnly.addEventListener("change", refresh);
      document.addEventListener("keydown", event => { if (event.key === "Escape") clear(); });

      // Details panel
      const details = document.getElementById("details");
      function hideDetails() { details.hidden = true; }
      function clear() { selected = null; hideDetails(); refresh(); }
      function link(id) {
        const a = html("a", id);
        a.href = "#";
        a.addEventListener("click", event => { event.preventDefault(); select(id); center(id); });
        return a;
      }
      function edgeItem(e, other) {
        const li = html("li");
        li.append(link(other));
        const badge = { declaredAndImported: "", importedOnly: "not declared", declaredOnly: "not imported" }[e.evidence];
        if (badge) li.append(html("span", badge, "badge"));
        e.violations.forEach(v => li.append(html("div", `${v.rule}: ${v.reason}`, `reason ${v.severity}`)));
        e.locations.slice(0, 3).forEach(location => li.append(html("div", location, "reason")));
        return li;
      }
      function select(id) {
        selected = id;
        const n = byId.get(id);
        details.replaceChildren();
        const close = html("button", "×", "close");
        close.setAttribute("aria-label", "Close");
        close.onclick = clear;
        details.append(close, html("h2", n.id));
        const facts = [n.kind, n.origin === "firstParty" ? null : n.origin, n.layer !== null && n.layer !== undefined ? `layer ${data.layers[n.layer]}` : null, ...n.groups.map(g => `group ${g}`)].filter(Boolean);
        details.append(html("div", facts.join(" · "), "meta"));
        if (n.path) details.append(html("div", n.path, "meta"));

        details.append(html("h3", "Metrics"));
        const table = html("table");
        const m = n.metrics;
        [["Fan-in", m.fanIn], ["Fan-out", m.fanOut], ["Instability", m.instability === null ? "–" : m.instability.toFixed(2)],
         ["Depth", m.depth], ["Transitive dependencies", m.transitive], ["Rebuilds when changed", m.impact]].forEach(([label, value]) => {
          const row = html("tr"); row.append(html("td", label), html("td", String(value))); table.append(row);
        });
        details.append(table);

        const deps = outgoing.get(id), users = incoming.get(id);
        details.append(html("h3", `Depends on (${deps.length})`));
        const depList = html("ul"); deps.forEach(e => depList.append(edgeItem(e, e.to))); details.append(depList);
        details.append(html("h3", `Used by (${users.length})`));
        const userList = html("ul"); users.forEach(e => userList.append(edgeItem(e, e.from))); details.append(userList);
        details.hidden = false;
        refresh();
      }

      apply();
      requestAnimationFrame(fit);
    })();
    </script>
    </body>
    </html>

    """#
}
