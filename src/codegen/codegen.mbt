///|
/// Dependency edge on a `#di.provide` function parameter.
#derive(Eq, @debug.Debug)
pub(all) struct DiDep {
  /// Function parameter name in source.
  param_name : String
  /// Target binding key name (defaults to `param_name`, overridden by `#di.inject`).
  key_name : String
  /// Optional qualifier specifier (`""`, `"Named:tag"`, or `"Tagged:tag"`).
  qualifier : String
  /// Whether missing target resolves to `None` instead of failing compilation.
  optional : Bool
  /// Declared parameter type string.
  ty : String
}

///|
/// Parsed `#di.provide` node in the compile-time dependency graph.
#derive(Eq, @debug.Debug)
pub(all) struct DiNode {
  /// Canonical key identifier (`name`, `name#tag`, or `name@tag`).
  id : String
  /// Base key name without qualifier.
  key_name : String
  /// Sanitized MoonBit identifier prefix for generated keys and struct fields.
  ident_name : String
  /// Source provider function name.
  fn_name : String
  /// Return type of the provider function.
  ty : String
  /// Declared lifetime name (`"Singleton"`, `"Scoped"`, `"Transient"`, or `"Custom:N:Name"`).
  lifetime : String
  /// Numeric hierarchy rank of `lifetime`.
  rank : Int32
  /// Normalized qualifier string (`""`, `"Named:tag"`, or `"Tagged:tag"`).
  qualifier : String
  /// Optional teardown function name `(T, Error?) -> Unit`.
  teardown : String?
  /// Whether the provider is declared `async`.
  is_async : Bool
  /// Whether the provider function can raise an error.
  raises : Bool
  /// Ordered parameter dependencies.
  deps : Array[DiDep]
  /// Source file path.
  file : String
  /// 1-based source line number.
  line : Int32
}

///|
/// Parsed `#di.decorate` declaration targeting a provider node.
#derive(Eq, @debug.Debug)
pub(all) struct DiDecorator {
  /// Canonical target node id (`name`, `name#tag`, or `name@tag`).
  target_id : String
  /// Source decorator function name.
  fn_name : String
  /// Whether the decorator accepts `(inner, scope)` (`true`) or `(inner)` (`false`).
  takes_scope : Bool
  /// Whether the decorator function is `async`.
  is_async : Bool
  /// Source file path.
  file : String
}

///|
/// Module-level configuration parsed from `#di.module(...)`.
#derive(Eq, @debug.Debug)
pub(all) struct DiModuleSpec {
  /// Generated module builder function name (default `"generated_module"`).
  name : String
  /// Whether to also emit a zero-hash-lookup static wiring struct.
  emit_static : Bool
  /// Generated static wiring struct name (default `"StaticApp"`).
  app_name : String
}

///|
/// Validated compile-time dependency graph ready for code generation or visualization.
#derive(Eq, @debug.Debug)
pub(all) struct DiGraph {
  /// Parsed `#di.module` configuration.
  spec : DiModuleSpec
  /// Declared `#di.provide` nodes in declaration order.
  nodes : Array[DiNode]
  /// Declared `#di.decorate` wrappers in declaration order.
  decorators : Array[DiDecorator]
}

///|
/// Reusable `@moonast/gen.Generator` implementation for `#di.*` annotations.
pub struct DiGenerator {
  /// Force emitting `StaticApp` even when `#di.module(static=true)` is not present.
  emit_static : Bool
  /// Default static wiring struct name when `#di.module` omits `app`.
  app_name : String
}

///|
/// Construct a `DiGenerator` with optional static AOT emission overrides.
pub fn DiGenerator::new(
  emit_static~ : Bool = false,
  app_name~ : String = "StaticApp",
) -> DiGenerator {
  { emit_static, app_name, }
}

///|
fn parse_inject_overrides(
  decl : @gen.Decl,
  file : String,
) -> Map[String, (String?, String, Bool)] raise {
  let inject_spec = @attr.Spec::new("di.inject")
    .optional("param", @attr.Kind::Str)
    .optional("key", @attr.Kind::Str)
    .optional("qualifier", @attr.Kind::Str)
    .optional("optional", @attr.Kind::Bool)
  let out : Map[String, (String?, String, Bool)] = Map([])
  for a in @attr.all(decl.attrs(), "di.inject") {
    let args = inject_spec.bind(a, file~)
    let param = args.str("param").unwrap_or("*")
    out[param] = (
      args.str("key"),
      normalize_qualifier(args.str("qualifier")),
      args.bool("optional").unwrap_or(false),
    )
  }
  out
}

///|

///|
fn collect_graph(decls : Array[@gen.Decl]) -> DiGraph raise {
  let mod_spec = @attr.Spec::new("di.module")
    .optional("name", @attr.Kind::Str)
    .optional("aot", @attr.Kind::Bool)
    .optional("app", @attr.Kind::Str)
  let provide_spec = @attr.Spec::new("di.provide")
    .optional("key", @attr.Kind::Str)
    .optional("lifetime", @attr.Kind::Str)
    .optional("qualifier", @attr.Kind::Str)
    .optional("teardown", @attr.Kind::Str)
  let dec_spec = @attr.Spec::new("di.decorate")
    .optional("key", @attr.Kind::Str)
    .optional("qualifier", @attr.Kind::Str)
  let mut spec : DiModuleSpec = {
    name: "generated_module",
    emit_static: false,
    app_name: "StaticApp",
  }
  let nodes : Array[DiNode] = []
  let decorators : Array[DiDecorator] = []
  for decl in decls {
    let attrs = decl.attrs()
    let file = decl.file()
    if @attr.find(attrs, "di.module") is Some(ma) {
      let args = mod_spec.bind(ma, file~)
      spec = {
        name: args.str("name").unwrap_or(spec.name),
        emit_static: args.bool("aot").unwrap_or(spec.emit_static),
        app_name: args.str("app").unwrap_or(spec.app_name),
      }
    } else if find_raw_attr(decl, "di.module") is Some(kv) {
      let st = kv.get("static").unwrap_or(kv.get("aot").unwrap_or("")) == "true"
      spec = {
        name: kv.get("name").unwrap_or(spec.name),
        emit_static: st || spec.emit_static,
        app_name: kv.get("app").unwrap_or(spec.app_name),
      }
    }
    if decl is Func(owner=None, name~, params~, returns~, is_async~, ..) {
      let prov_kv : (String, String, String, String?, Bool)? = if @attr.find(
          attrs, "di.provide",
        )
        is Some(pa) {
        let args = provide_spec.bind(pa, file~)
        Some(
          (
            args.str("key").unwrap_or(name),
            args.str("lifetime").unwrap_or("Scoped"),
            normalize_qualifier(args.str("qualifier")),
            args.str("teardown"),
            is_async,
          ),
        )
      } else if find_raw_attr(decl, "di.provide") is Some(kv) {
        Some(
          (
            kv.get("key").unwrap_or(name),
            kv.get("lifetime").unwrap_or("Scoped"),
            normalize_qualifier(kv.get("qualifier")),
            kv.get("teardown"),
            is_async || kv.get("async").unwrap_or("") == "true",
          ),
        )
      } else {
        None
      }
      if prov_kv is Some((key_name, lifetime, qualifier, teardown, async_flag)) {
        let id = canonical_id(key_name, qualifier)
        let injects = parse_inject_overrides(decl, file)
        let deps : Array[DiDep] = []
        for p in params {
          guard p.name is Some(pname) else { continue }
          let pty = p.ty.unwrap_or("")
          let (ov_key, ov_qual, ov_opt) = match injects.get(pname) {
            Some(v) => v
            None => injects.get("*").unwrap_or((None, "", false))
          }
          deps.push({
            param_name: pname,
            key_name: ov_key.unwrap_or(pname),
            qualifier: ov_qual,
            optional: ov_opt || @gen.is_optional(pty[:]),
            ty: pty,
          })
        }
        nodes.push({
          id,
          key_name,
          ident_name: sanitize_ident(id),
          fn_name: name,
          ty: returns.unwrap_or("Unit"),
          lifetime,
          rank: parse_lifetime_rank(lifetime),
          qualifier,
          teardown,
          is_async: async_flag,
          raises: decl.raises() != "",
          deps,
          file,
          line: decl.span().line,
        })
      }
      if @attr.find(attrs, "di.decorate") is Some(da) {
        let args = dec_spec.bind(da, file~)
        let key_name = args.str("key").unwrap_or(name)
        let qualifier = normalize_qualifier(args.str("qualifier"))
        decorators.push({
          target_id: canonical_id(key_name, qualifier),
          fn_name: name,
          takes_scope: params.length() >= 2,
          is_async,
          file,
        })
      } else if find_raw_attr(decl, "di.decorate") is Some(kv) {
        let key_name = kv.get("key").unwrap_or(name)
        let qualifier = normalize_qualifier(kv.get("qualifier"))
        decorators.push({
          target_id: canonical_id(key_name, qualifier),
          fn_name: name,
          takes_scope: params.length() >= 2,
          is_async: is_async || kv.get("async").unwrap_or("") == "true",
          file,
        })
      }
    }
  }
  { spec, nodes, decorators, }
}

///|
/// Parse and statically validate all `#di.*` declarations from pre-parsed AST declarations.
pub fn analyze(decls : Array[@gen.Decl]) -> DiGraph raise {
  let graph = collect_graph(decls)
  validate_graph(graph)
  graph
}

///|
/// Parse and statically validate all `#di.*` declarations directly from `(filename, source)` pairs.
pub fn analyze_sources(sources : Array[(String, String)]) -> DiGraph raise {
  let decls : Array[@gen.Decl] = []
  for pair in sources {
    let (file, src) = pair
    for d in @gen.read(file, src) {
      decls.push(d)
    }
  }
  analyze(decls)
}

///|
/// Generator identifier reported to `@moonast/gen`.
pub impl @gen.Generator for DiGenerator with fn name(_self) {
  "moondi"
}

///|
/// Generate typed `@moondi.Key` values, module wiring, decorators, and optional
/// zero-hash-lookup `StaticApp` code from `#di.*` declarations.
pub impl @gen.Generator for DiGenerator with fn generate(self, decls) {
  let graph = analyze(decls)
  let by_id : Map[String, DiNode] = Map([])
  for n in graph.nodes {
    by_id[n.id] = n
  }
  let out : Array[@quote.Code] = []
  for n in graph.nodes {
    let key_ident = @quote.ident("\{n.ident_name}_key")
    let key_str = @quote.string(n.key_name)
    let ty_tpl = @quote.ty(n.ty)
    let rhs = match qualifier_expr(n.qualifier) {
      Some(qe) => "@moondi.key($name, qualifier=\{qe})"
      None => "@moondi.key($name)"
    }
    let tpl = @quote.items("pub let $key_ident : @moondi.Key[$T] = \{rhs}")
      .set("key_ident", key_ident)
      .set("T", ty_tpl.render())
      .set("name", key_str)
    out.push(tpl.render())
  }
  let mut body = "@moondi.Module::new()"
  for n in graph.nodes {
    let arg_parts : Array[String] = []
    let dep_ids : Array[String] = []
    for d in n.deps {
      let dep_id = canonical_id(d.key_name, d.qualifier)
      match by_id.get(dep_id) {
        Some(dep) => {
          dep_ids.push("\{dep.ident_name}_key.id()")
          if d.optional {
            if n.is_async {
              arg_parts.push("scope.get_optional_async(\{dep.ident_name}_key)")
            } else {
              arg_parts.push("scope.get_optional(\{dep.ident_name}_key)")
            }
          } else if n.is_async {
            arg_parts.push("scope.get_async(\{dep.ident_name}_key)")
          } else {
            arg_parts.push("scope[\{dep.ident_name}_key]")
          }
        }
        None => arg_parts.push("None")
      }
    }
    let args = arg_parts.join(", ")
    let call_expr = if args == "" {
      "\{n.fn_name}()"
    } else {
      "\{n.fn_name}(\{args})"
    }
    let method_name = if n.is_async { "provide_async" } else { "provide" }
    let life_str = lifetime_expr(n.lifetime)
    let joined_deps = dep_ids.join(", ")
    let deps_clause = if dep_ids.length() > 0 {
      ", deps=[\{joined_deps}]"
    } else {
      ""
    }
    let td_clause = match n.teardown {
      Some(td) => ", teardown=\{td}"
      None => ""
    }
    body = "\{body}.\{method_name}(\{n.ident_name}_key, scope => \{call_expr}, lifetime=\{life_str}\{deps_clause}\{td_clause})"
  }
  for dec in graph.decorators {
    guard by_id.get(dec.target_id) is Some(target) else { continue }
    let dec_method = if dec.is_async { "decorate_async" } else { "decorate" }
    let call = if dec.takes_scope {
      "\{dec.fn_name}(raw, scope)"
    } else {
      "\{dec.fn_name}(raw)"
    }
    body = "\{body}.\{dec_method}(\{target.ident_name}_key, (raw, scope) => \{call})"
  }
  let fn_ident = @quote.ident(graph.spec.name)
  let mod_tpl = @quote.items("pub fn $fn_name() -> @moondi.Module { $body }")
    .set("fn_name", fn_ident)
    .set("body", @quote.expr(body).render())
  out.push(mod_tpl.render())
  if self.emit_static || graph.spec.emit_static {
    let app_name = if graph.spec.app_name != "StaticApp" {
      graph.spec.app_name
    } else {
      self.app_name
    }
    out.push(render_static_app(graph, app_name~))
  }
  @quote.join(out)
}
