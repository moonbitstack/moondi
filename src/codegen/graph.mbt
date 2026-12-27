///|
fn normalize_qualifier(raw : String?) -> String {
  match raw {
    None => ""
    Some(q) =>
      if q == "" || q == "Default" {
        ""
      } else if q.has_prefix("Named:") || q.has_prefix("Tagged:") {
        q
      } else {
        "Named:\{q}"
      }
  }
}

///|
fn canonical_id(key_name : String, qualifier : String) -> String {
  if qualifier.has_prefix("Named:") {
    "\{key_name}#\{qualifier[6:]}"
  } else if qualifier.has_prefix("Tagged:") {
    "\{key_name}@\{qualifier[7:]}"
  } else {
    key_name
  }
}

///|
fn sanitize_ident(raw : String) -> String {
  let sb = StringBuilder()
  for ch in raw {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_'
    sb.write_char(if ok { ch } else { '_' })
  }
  sb.to_string()
}

///|
fn parse_int_simple(s : StringView) -> Int32 {
  let mut acc = 0
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
    }
  }
  acc
}

///|
fn parse_lifetime_rank(life : String) -> Int32 {
  if life == "Singleton" {
    0
  } else if life == "Scoped" {
    1
  } else if life == "Transient" {
    2
  } else if life.has_prefix("Custom:") {
    let rest = life[7:].to_owned()
    parse_int_simple(
      match rest.find(":") {
        Some(i) => rest[:i]
        None => rest[:]
      },
    )
  } else {
    1
  }
}

///|
fn lifetime_expr(life : String) -> String {
  if life.has_prefix("Custom:") {
    let rest = life[7:].to_owned()
    if rest.find(":") is Some(i) {
      let r = parse_int_simple(rest[:i])
      "Custom(rank=\{r}, name=\"\{rest[i + 1:]}\")"
    } else {
      "Scoped"
    }
  } else {
    life
  }
}

///|
fn qualifier_expr(qualifier : String) -> String? {
  if qualifier.has_prefix("Named:") {
    Some("Named(\"\{qualifier[6:]}\")")
  } else if qualifier.has_prefix("Tagged:") {
    Some("Tagged(\"\{qualifier[7:]}\")")
  } else {
    None
  }
}

///|
fn is_captive_edge(holder : DiNode, dep : DiNode) -> Bool {
  if holder.lifetime == "Transient" {
    false
  } else if dep.lifetime == "Transient" {
    true
  } else {
    holder.rank < dep.rank
  }
}

///|
fn validate_graph(graph : DiGraph) -> Unit raise {
  let by_id : Map[String, DiNode] = Map([])
  for n in graph.nodes {
    by_id[n.id] = n
  }
  let errors : Array[String] = []
  for n in graph.nodes {
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      match by_id.get(dep_id) {
        None =>
          if !d.optional {
            errors.push(
              "missing binding in \{n.file}:\{n.line}: `\{n.id}` requires `\{dep_id}`",
            )
          }
        Some(dep) =>
          if is_captive_edge(n, dep) {
            errors.push(
              "captive dependency in \{n.file}:\{n.line}: \{n.id} (\{n.lifetime}) cannot depend on \{dep.id} (\{dep.lifetime})",
            )
          }
      }
    }
  }
  for dec in graph.decorators {
    if !by_id.contains(dec.target_id) {
      errors.push(
        "dangling decorator in \{dec.file}: `\{dec.fn_name}` targets missing `\{dec.target_id}`",
      )
    }
  }
  let next_idx : Ref[Int32] = Ref(0)
  let indices : Map[String, Int32] = Map([])
  let lowlink : Map[String, Int32] = Map([])
  let on_stack : Map[String, Bool] = Map([])
  let stack : Array[String] = []
  fn strongconnect(v : String) -> Unit {
    let idx = next_idx.val
    next_idx.val = idx + 1
    indices[v] = idx
    lowlink[v] = idx
    stack.push(v)
    on_stack[v] = true
    if by_id.get(v) is Some(n) {
      for d in n.deps {
        let w = canonical_id(d.key_name, d.qualifier)
        if !by_id.contains(w) {
          continue
        }
        if !indices.contains(w) {
          strongconnect(w)
          let lv = lowlink.get(v).unwrap_or(idx)
          let lw = lowlink.get(w).unwrap_or(idx)
          if lw < lv {
            lowlink[v] = lw
          }
        } else if on_stack.get(w).unwrap_or(false) {
          let lv = lowlink.get(v).unwrap_or(idx)
          let iw = indices.get(w).unwrap_or(idx)
          if iw < lv {
            lowlink[v] = iw
          }
        }
      }
    }
    if lowlink.get(v) == indices.get(v) {
      let comp : Array[String] = []
      while stack.length() > 0 {
        let w = stack.unsafe_pop()
        on_stack[w] = false
        comp.push(w)
        if w == v {
          break
        }
      }
      let self_loop = comp.length() == 1 &&
        (match by_id.get(v) {
          Some(n) =>
            n.deps.iter().any(d => canonical_id(d.key_name, d.qualifier) == v)
          None => false
        })
      if comp.length() > 1 || self_loop {
        let chain : Array[String] = []
        for i = comp.length() - 1; i >= 0; i = i - 1 {
          chain.push(comp[i])
        }
        chain.push(chain[0])
        let loc = match by_id.get(chain[0]) {
          Some(n) => "\{n.file}:\{n.line}"
          None => "<unknown>"
        }
        let path = chain.join(" -> ")
        errors.push("circular dependency in \{loc}: \{path}")
      }
    }
  }
  for n in graph.nodes {
    if !indices.contains(n.id) {
      strongconnect(n.id)
    }
  }
  if errors.length() > 0 {
    fail(errors.join("\n"))
  }
}

///|
/// Return the validated nodes in dependency-first topological order (Kahn's algorithm),
/// preserving declaration order among independent bindings.
pub fn DiGraph::topo_order(self : DiGraph) -> Array[DiNode] {
  let n = self.nodes.length()
  let by_id : Map[String, Int32] = Map([])
  for i in 0..<n {
    by_id[self.nodes[i].id] = i
  }
  let in_deg : Array[Int32] = Array::make(n, 0)
  let adj : Array[Array[Int32]] = Array::makei(n, _ => [])
  for i in 0..<n {
    for d in self.nodes[i].deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      if by_id.get(dep_id) is Some(dep_idx) && dep_idx != i {
        adj[dep_idx].push(i)
        in_deg[i] = in_deg[i] + 1
      }
    }
  }
  let visited : Array[Bool] = Array::make(n, false)
  let ordered : Array[DiNode] = []
  let mut progress = true
  while ordered.length() < n && progress {
    progress = false
    for i in 0..<n {
      if !visited[i] && in_deg[i] == 0 {
        visited[i] = true
        ordered.push(self.nodes[i])
        for nxt in adj[i] {
          in_deg[nxt] = in_deg[nxt] - 1
        }
        progress = true
        break
      }
    }
  }
  ordered
}

///|
/// Export this compile-time dependency graph in Graphviz DOT format.
pub fn DiGraph::to_dot(self : DiGraph) -> String {
  let sb = StringBuilder()
  sb.write_string("digraph moondi {\n")
  for n in self.nodes {
    sb.write_string("  \"\{n.id}\" [label=\"\{n.id} (\{n.lifetime})\"];\n")
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      sb.write_string("  \"\{n.id}\" -> \"\{dep_id}\";\n")
    }
  }
  sb.write_string("}\n")
  sb.to_string()
}

///|
/// Export this compile-time dependency graph in Mermaid `flowchart TD` format.
pub fn DiGraph::to_mermaid(self : DiGraph) -> String {
  let sb = StringBuilder()
  sb.write_string("flowchart TD\n")
  for n in self.nodes {
    sb.write_string("  \{n.ident_name}[\"\{n.id} (\{n.lifetime})\"]\n")
  }
  for n in self.nodes {
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      let dep_ident = sanitize_ident(dep_id)
      sb.write_string("  \{n.ident_name} --> \{dep_ident}\n")
    }
  }
  sb.to_string()
}

///|
/// Export this compile-time dependency graph in JSON format.
pub fn DiGraph::to_graph_json(self : DiGraph) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"nodes\":[")
  for i in 0..<self.nodes.length() {
    let n = self.nodes[i]
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string(
      "{\"id\":\"\{n.id}\",\"lifetime\":\"\{n.lifetime}\",\"rank\":\{n.rank}}",
    )
  }
  sb.write_string("],\"edges\":[")
  let mut first_e = true
  for n in self.nodes {
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      if !first_e {
        sb.write_string(",")
      }
      first_e = false
      let opt = if d.optional { "true" } else { "false" }
      sb.write_string(
        "{\"from\":\"\{n.id}\",\"to\":\"\{dep_id}\",\"optional\":\{opt}}",
      )
    }
  }
  sb.write_string("]}")
  sb.to_string()
}
