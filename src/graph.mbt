///|
/// Captive dependency edge discovered during static graph analysis.
#derive(@debug.Debug)
pub(all) struct CaptiveIssue {
  /// Label of the longer-lived holder binding.
  holder : String
  /// Lifetime of the holder binding.
  holder_life : Lifetime
  /// Label of the shorter-lived captured dependency.
  captive : String
  /// Lifetime of the captured dependency.
  captive_life : Lifetime
  /// Declaration site of the holder binding.
  loc : SourceLoc
}

///|
/// Dangling dependency edge discovered during static graph analysis.
#derive(@debug.Debug)
pub(all) struct MissingIssue {
  /// Label of the binding, multi-binding element, or decorator referencing the missing key.
  from : String
  /// Unregistered numeric key id.
  missing_id : Int32
  /// Edge category: `"provider"`, `"set"`, `"map"`, or `"decorator"`.
  kind : String
  /// Declaration site of the dangling edge.
  loc : SourceLoc
}

///|
/// Full static graph diagnostic produced in a single pass by `Module::check_all`.
/// Lists every strongly-connected dependency cycle (Tarjan SCC), every dangling edge
/// across providers, multi-bindings, and decorators, every captive dependency, and
/// every dead (unreferenced or unreachable) binding.
#derive(@debug.Debug)
pub(all) struct GraphReport {
  /// All strongly-connected dependency cycles discovered in the module graph.
  cycles : Array[Array[String]]
  /// All dangling dependency edges across providers, `SetKey`/`MapKey` items, and decorators.
  missing : Array[MissingIssue]
  /// All captive dependency violations (`holder_life` capturing shorter-lived `captive_life`).
  captives : Array[CaptiveIssue]
  /// Binding labels that are unreachable from roots (or completely isolated when no roots are marked).
  dead_bindings : Array[String]
}

///|
/// Return `true` when the graph contains zero cycles, zero missing edges, and zero captives.
pub fn GraphReport::is_ok(self : GraphReport) -> Bool {
  self.cycles.is_empty() && self.missing.is_empty() && self.captives.is_empty()
}

///|
fn check_multi_items(
  bindings : Map[Int32, ErasedBinding],
  items : Array[ErasedMultiItem],
  missing : Array[MissingIssue],
  captives : Array[CaptiveIssue],
  in_degree : Map[Int32, Int32],
) -> Unit {
  for item in items {
    let b = item.binding
    for dep_id in b.deps {
      match bindings.get(dep_id) {
        None =>
          missing.push({
            from: b.label,
            missing_id: dep_id,
            kind: item.kind,
            loc: b.loc,
          })
        Some(dep) => {
          in_degree[dep_id] = in_degree.get(dep_id).unwrap_or(0) + 1
          if is_captive(b.lifetime, dep.lifetime) {
            captives.push({
              holder: b.label,
              holder_life: b.lifetime,
              captive: dep.label,
              captive_life: dep.lifetime,
              loc: b.loc,
            })
          }
        }
      }
    }
  }
}

///|
fn tarjan_cycles(mod_ : Module) -> Array[(Array[String], SourceLoc)] {
  let next_idx : Ref[Int32] = Ref(0)
  let indices : Map[Int32, Int32] = Map([])
  let lowlink : Map[Int32, Int32] = Map([])
  let on_stack : Map[Int32, Bool] = Map([])
  let stack : Array[Int32] = []
  let cycles : Array[(Array[String], SourceLoc)] = []
  fn strongconnect(v : Int32) -> Unit {
    let idx = next_idx.val
    next_idx.val = idx + 1
    indices[v] = idx
    lowlink[v] = idx
    stack.push(v)
    on_stack[v] = true
    if mod_.bindings.get(v) is Some(b) {
      for w in b.deps {
        if !mod_.bindings.contains(w) {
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
      let comp : Array[Int32] = []
      while stack.length() > 0 {
        let w = stack.unsafe_pop()
        on_stack[w] = false
        comp.push(w)
        if w == v {
          break
        }
      }
      let is_self_loop = comp.length() == 1 &&
        (match mod_.bindings.get(v) {
          Some(b) => b.deps.contains(v)
          None => false
        })
      if comp.length() > 1 || is_self_loop {
        let chain : Array[String] = []
        let mut first_loc : SourceLoc? = None
        for i = comp.length() - 1; i >= 0; i = i - 1 {
          let cid = comp[i]
          if mod_.bindings.get(cid) is Some(cb) {
            if first_loc is None {
              first_loc = Some(cb.loc)
            }
            chain.push(cb.label)
          }
        }
        if chain.length() > 0 {
          chain.push(chain[0])
        }
        if first_loc is Some(loc) {
          cycles.push((chain, loc))
        }
      }
    }
  }
  for id in mod_.order {
    if !indices.contains(id) {
      strongconnect(id)
    }
  }
  cycles
}

///|
fn compute_dead_bindings(
  mod_ : Module,
  in_degree : Map[Int32, Int32],
) -> Array[String] {
  let seeds : Array[Int32] = []
  for r in mod_.roots {
    if mod_.bindings.contains(r) && !seeds.contains(r) {
      seeds.push(r)
    }
  }
  for lc in mod_.lifecycles {
    if lc.key_id is Some(kid) && mod_.bindings.contains(kid) {
      if !seeds.contains(kid) {
        seeds.push(kid)
      }
    }
    for d in lc.deps {
      if mod_.bindings.contains(d) && !seeds.contains(d) {
        seeds.push(d)
      }
    }
  }
  let dead : Array[String] = []
  if seeds.length() > 0 {
    let seen : Map[Int32, Bool] = Map([])
    let work = seeds.copy()
    while work.length() > 0 {
      let cur = work.unsafe_pop()
      if seen.get(cur).unwrap_or(false) {
        continue
      }
      seen[cur] = true
      if mod_.bindings.get(cur) is Some(b) {
        for dep in b.deps {
          if mod_.bindings.contains(dep) && !seen.get(dep).unwrap_or(false) {
            work.push(dep)
          }
        }
      }
    }
    for id in mod_.order {
      if !seen.get(id).unwrap_or(false) {
        if mod_.bindings.get(id) is Some(b) {
          dead.push(b.label)
        }
      }
    }
  } else {
    for id in mod_.order {
      guard mod_.bindings.get(id) is Some(b) else { continue }
      let has_in = in_degree.get(id).unwrap_or(0) > 0
      let has_out = b.deps.length() > 0
      if !has_in && !has_out && mod_.order.length() > 1 {
        dead.push(b.label)
      }
    }
  }
  dead
}

///|
/// Run single-pass Tarjan SCC and static graph validation, collecting every cycle,
/// dangling provider/multi-binding/decorator edge, captive dependency, and dead binding.
pub fn Module::check_all(self : Module) -> GraphReport {
  let missing : Array[MissingIssue] = []
  let captives : Array[CaptiveIssue] = []
  let in_degree : Map[Int32, Int32] = Map([])
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    for dep_id in b.deps {
      match self.bindings.get(dep_id) {
        None =>
          missing.push({
            from: b.label,
            missing_id: dep_id,
            kind: "provider",
            loc: b.loc,
          })
        Some(dep) => {
          in_degree[dep_id] = in_degree.get(dep_id).unwrap_or(0) + 1
          if is_captive(b.lifetime, dep.lifetime) {
            captives.push({
              holder: b.label,
              holder_life: b.lifetime,
              captive: dep.label,
              captive_life: dep.lifetime,
              loc: b.loc,
            })
          }
        }
      }
    }
  }
  for _, items in self.set_items {
    check_multi_items(self.bindings, items, missing, captives, in_degree)
  }
  for _, items in self.map_items {
    check_multi_items(self.bindings, items, missing, captives, in_degree)
  }
  for key_id, decs in self.decorators {
    if !self.bindings.contains(key_id) {
      for d in decs {
        missing.push({
          from: d.key_label,
          missing_id: key_id,
          kind: "decorator",
          loc: d.loc,
        })
      }
    } else {
      in_degree[key_id] = in_degree.get(key_id).unwrap_or(0) + 1
    }
  }
  let scc_cycles = tarjan_cycles(self)
  let cycles = scc_cycles.map(pair => pair.0)
  let dead_bindings = compute_dead_bindings(self, in_degree)
  { cycles, missing, captives, dead_bindings, }
}

///|
/// Statically validate the declared dependency graph for missing bindings, cycles, and captive dependencies.
/// Raises `MissingBinding`, `CaptiveDependency`, or `CircularDependency` with the declaration location.
pub fn Module::check(self : Module) -> Unit raise DiError {
  let report = self.check_all()
  if report.missing.length() > 0 {
    let m = report.missing[0]
    raise MissingBinding(key="id:\{m.missing_id}", loc=m.loc)
  }
  if report.captives.length() > 0 {
    let c = report.captives[0]
    raise CaptiveDependency(
      holder=c.holder,
      holder_life=c.holder_life,
      captive=c.captive,
      captive_life=c.captive_life,
      loc=c.loc,
    )
  }
  let scc_cycles = tarjan_cycles(self)
  if scc_cycles.length() > 0 {
    let (chain, loc) = scc_cycles[0]
    raise CircularDependency(chain~, loc~)
  }
}

///|
fn escape_label(s : String) -> String {
  s.replace_all(old="\"", new="'")
}

///|
/// Export the module dependency graph in Graphviz DOT format.
/// Nodes are labelled with key labels and lifetimes; edges point from holder to dependency.
pub fn Module::to_dot(self : Module) -> String {
  let sb = StringBuilder()
  sb.write_string("digraph moondi {\n")
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    let life = b.lifetime.label()
    sb.write_string("  \"\{b.label}\" [label=\"\{b.label} (\{life})\"];\n")
    for dep_id in b.deps {
      if self.bindings.get(dep_id) is Some(dep) {
        sb.write_string("  \"\{b.label}\" -> \"\{dep.label}\";\n")
      }
    }
  }
  sb.write_string("}\n")
  sb.to_string()
}

///|
/// Export the module dependency graph in Mermaid `flowchart TD` format.
/// Nodes display key labels and lifetimes; edges point from holder to dependency.
pub fn Module::to_mermaid(self : Module) -> String {
  let sb = StringBuilder()
  sb.write_string("flowchart TD\n")
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    let label = escape_label("\{b.label} (\{b.lifetime.label()})")
    sb.write_string("  n\{id}[\"\{label}\"]\n")
  }
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    for dep_id in b.deps {
      if self.bindings.contains(dep_id) {
        sb.write_string("  n\{id} --> n\{dep_id}\n")
      }
    }
  }
  sb.to_string()
}

///|
/// Export the module dependency graph in JSON format.
/// Returns an object with `nodes` (`id`, `label`, `lifetime`) and `edges` (`from`, `to`).
pub fn Module::to_graph_json(self : Module) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"nodes\":[")
  let mut first_n = true
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    if !first_n {
      sb.write_string(",")
    }
    first_n = false
    let life = b.lifetime.label()
    sb.write_string(
      "{\"id\":\{id},\"label\":\"\{b.label}\",\"lifetime\":\"\{life}\"}",
    )
  }
  sb.write_string("],\"edges\":[")
  let mut first_e = true
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    for dep_id in b.deps {
      if !first_e {
        sb.write_string(",")
      }
      first_e = false
      sb.write_string("{\"from\":\{id},\"to\":\{dep_id}}")
    }
  }
  sb.write_string("]}")
  sb.to_string()
}
