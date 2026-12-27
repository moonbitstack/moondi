///|
fn parse_raw_attr(raw : String) -> (String, Map[String, String]) {
  let s = raw.trim().to_owned()
  let body = if s.has_prefix("#") { s[1:].to_owned() } else { s }
  let (name, args_str) = match body.find("(") {
    Some(open) => {
      let nm = body[:open].to_owned()
      let rest = body[open + 1:].to_owned()
      let inner = match rest.rev_find(")") {
        Some(close) => rest[:close].to_owned()
        None => rest
      }
      (nm, inner)
    }
    None => (body, "")
  }
  let kv : Map[String, String] = Map([])
  let chars = args_str.to_array()
  let mut i = 0
  let len = chars.length()
  while i < len {
    while i < len && (chars[i] == ' ' || chars[i] == ',' || chars[i] == '\t') {
      i = i + 1
    }
    let ks = StringBuilder()
    while i < len && chars[i] != '=' && chars[i] != ',' {
      ks.write_char(chars[i])
      i = i + 1
    }
    let key = ks.to_string().trim().to_owned()
    if i >= len || chars[i] != '=' {
      if key != "" {
        kv[key] = "true"
      }
      continue
    }
    i = i + 1
    while i < len && (chars[i] == ' ' || chars[i] == '\t') {
      i = i + 1
    }
    let vs = StringBuilder()
    if i < len && chars[i] == '"' {
      i = i + 1
      while i < len && chars[i] != '"' {
        vs.write_char(chars[i])
        i = i + 1
      }
      if i < len && chars[i] == '"' {
        i = i + 1
      }
    } else {
      while i < len && chars[i] != ',' {
        vs.write_char(chars[i])
        i = i + 1
      }
    }
    if key != "" {
      kv[key] = vs.to_string().trim().to_owned()
    }
  }
  (name, kv)
}

///|
fn find_raw_attr(decl : @gen.Decl, target : String) -> Map[String, String]? {
  for a in @attr.malformed(decl.attrs(), "di") {
    let (nm, kv) = parse_raw_attr(a.raw)
    if nm == target {
      return Some(kv)
    }
  }
  None
}

///|
/// Emit a zero-hash-lookup static AOT wiring struct (`StaticApp`), its topological
/// `build()` constructor, `close(failure?)` LIFO teardown method, and `topo_order()`.
pub fn render_static_app(
  graph : DiGraph,
  app_name~ : String = "StaticApp",
) -> @quote.Code raise {
  let ordered = graph.topo_order()
  let by_id : Map[String, DiNode] = Map([])
  for n in ordered {
    by_id[n.id] = n
  }
  let mut any_async = false
  let mut any_raises = false
  for n in ordered {
    if n.is_async {
      any_async = true
    }
    if n.raises {
      any_raises = true
    }
  }
  for dec in graph.decorators {
    if dec.is_async {
      any_async = true
    }
  }
  let sb = StringBuilder()
  sb.write_string("pub struct \{app_name} {\n")
  for n in ordered {
    sb.write_string("  \{n.ident_name} : \{n.ty}\n")
  }
  sb.write_string("}\n\n")
  let async_kw = if any_async { "async " } else { "" }
  let raise_kw = if !any_async && any_raises { " raise" } else { "" }
  sb.write_string(
    "pub \{async_kw}fn \{app_name}::build() -> \{app_name}\{raise_kw} {\n",
  )
  for n in ordered {
    let args : Array[String] = []
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      match by_id.get(dep_id) {
        Some(dep) =>
          if d.optional {
            args.push("Some(\{dep.ident_name})")
          } else {
            args.push(dep.ident_name)
          }
        None => args.push("None")
      }
    }
    let joined_args = args.join(", ")
    let mut cur_expr = "\{n.fn_name}(\{joined_args})"
    for dec in graph.decorators {
      if dec.target_id == n.id && !dec.takes_scope {
        cur_expr = "\{dec.fn_name}(\{cur_expr})"
      }
    }
    sb.write_string("  let \{n.ident_name} = \{cur_expr}\n")
  }
  let field_inits = ordered.map(n => n.ident_name).join(", ")
  sb.write_string("  { \{field_inits} }\n}\n\n")
  sb.write_string(
    "pub fn \{app_name}::close(self : \{app_name}, failure? : Error) -> Unit {\n",
  )
  let mut has_td = false
  for i = ordered.length() - 1; i >= 0; i = i - 1 {
    let n = ordered[i]
    if n.teardown is Some(td) {
      has_td = true
      sb.write_string("  \{td}(self.\{n.ident_name}, failure)\n")
    }
  }
  if !has_td {
    sb.write_string("  ignore(self)\n  ignore(failure)\n")
  }
  sb.write_string("}\n\n")
  let labels = ordered.map(n => "\"\{n.id}\"").join(", ")
  sb.write_string(
    "pub fn \{app_name}::topo_order() -> Array[String] {\n  [\{labels}]\n}\n",
  )
  @quote.items(sb.to_string()[:]).render()
}

///|
/// Emit a `.mbtp` predicate file certifying strict topological edge ordering and
/// non-captive lifetime ranks for every dependency edge in `graph`.
pub fn render_topo_proof(graph : DiGraph) -> String {
  let ordered = graph.topo_order()
  let sb = StringBuilder()
  sb.write_string("// Generated topological rank proof predicates for moondi\n")
  sb.write_string("predicate valid_topo_node(idx : Int) {\n")
  sb.write_string("  idx >= 0 && idx < \{ordered.length()}\n")
  sb.write_string("}\n\n")
  sb.write_string(
    "predicate strict_topo_edge(holder_rank : Int, dep_rank : Int) {\n",
  )
  sb.write_string("  holder_rank > dep_rank\n")
  sb.write_string("}\n\n")
  sb.write_string(
    "predicate non_captive_edge(holder_life : Int, dep_life : Int) {\n",
  )
  sb.write_string("  holder_life >= dep_life\n")
  sb.write_string("}\n")
  sb.to_string()
}

///|
/// Emit companion MoonBit `where { proof_ensure: ... }` lemmas matching
/// `render_topo_proof(graph)` so `moon prove` statically certifies every
/// node rank and edge of the compiled `StaticApp` graph with Z3.
pub fn render_topo_proof_mbt(graph : DiGraph) -> String {
  let ordered = graph.topo_order()
  let topo_rank : Map[String, Int32] = Map([])
  for i in 0..<ordered.length() {
    topo_rank[ordered[i].id] = i
  }
  let by_id : Map[String, DiNode] = Map([])
  for n in ordered {
    by_id[n.id] = n
  }
  let clauses : Array[String] = ["ok == true"]
  let runtime_checks : Array[String] = []
  for i in 0..<ordered.length() {
    clauses.push("valid_topo_node(\{i})")
  }
  for n in ordered {
    let u_rank = topo_rank.get(n.id).unwrap_or(0)
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      if by_id.get(dep_id) is Some(dep) {
        let v_rank = topo_rank.get(dep.id).unwrap_or(0)
        let u_life = if n.lifetime == "Transient" { 1000000 } else { n.rank }
        let v_life = if dep.lifetime == "Transient" {
          1000000
        } else {
          dep.rank
        }
        clauses.push("strict_topo_edge(\{u_rank}, \{v_rank})")
        clauses.push("non_captive_edge(\{u_life}, \{v_life})")
        runtime_checks.push("(\{u_rank} > \{v_rank} && \{u_life} >= \{v_life})")
      }
    }
  }
  let ensure_expr = clauses.join(" && ")
  let body = if runtime_checks.length() == 0 {
    "true"
  } else {
    runtime_checks.join(" && ")
  }
  "///|\npub fn verify_static_graph() -> Bool where {\n  proof_ensure: ok => \{ensure_expr},\n} {\n  \{body}\n}\n"
}
