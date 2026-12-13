///|
priv struct DiNode {
  key_name : String
  fn_name : String
  ty : String
  lifetime : String
  deps : Array[String]
  file : String
}

///|
priv struct DiGenerator {}

///|
fn parse_lifetime_rank(life : String) -> Int32 {
  match life {
    "Singleton" => 0
    "Scoped" => 1
    "Transient" => 2
    _ => 1
  }
}

///|
fn collect_nodes(decls : Array[@gen.Decl]) -> Array[DiNode] raise {
  let provide_spec = @attr.Spec::new("di.provide")
    .optional("key", @attr.Kind::Str)
    .optional("lifetime", @attr.Kind::Str)
    .optional("qualifier", @attr.Kind::Str)
  let nodes : Array[DiNode] = []
  for decl in decls {
    if decl is Func(owner=None, name~, params~, returns~, attrs~, file~, ..) {
      if @attr.find(attrs, "di.provide") is Some(a) {
        let args = provide_spec.bind(a, file~)
        let key_name = match args.str("key") {
          Some(k) => k
          None => name
        }
        let lifetime = match args.str("lifetime") {
          Some(l) => l
          None => "Scoped"
        }
        let ty = match returns {
          Some(r) => r
          None => "Unit"
        }
        let deps : Array[String] = []
        for p in params {
          if p.name is Some(pname) {
            deps.push(pname)
          }
        }
        nodes.push({ key_name, fn_name: name, ty, lifetime, deps, file, })
      }
    }
  }
  nodes
}

///|
fn validate_nodes(nodes : Array[DiNode]) -> Unit raise {
  let by_key : Map[String, DiNode] = Map([])
  for n in nodes {
    by_key[n.key_name] = n
  }
  // Check captive dependencies.
  for n in nodes {
    for d in n.deps {
      if by_key.get(d) is Some(dep) {
        if parse_lifetime_rank(n.lifetime) < parse_lifetime_rank(dep.lifetime) {
          fail(
            "captive dependency in \{n.file}: \{n.key_name} (\{n.lifetime}) cannot depend on \{dep.key_name} (\{dep.lifetime})",
          )
        }
      }
    }
  }
  // Check cycles.
  let state : Map[String, Int32] = Map([])
  fn dfs(k : String) -> Unit raise {
    match state.get(k) {
      Some(2) => return
      Some(1) => fail("circular dependency involving `\{k}`")
      _ => ()
    }
    guard by_key.get(k) is Some(n) else { return }
    state[k] = 1
    for d in n.deps {
      dfs(d)
    }
    state[k] = 2
  }
  for n in nodes {
    dfs(n.key_name)
  }
}

///|
impl @gen.Generator for DiGenerator with fn name(_self) {
  "moondi"
}

///|
impl @gen.Generator for DiGenerator with fn generate(_self, decls) {
  let nodes = collect_nodes(decls)
  validate_nodes(nodes)
  let out : Array[@quote.Code] = []
  for n in nodes {
    let key_ident = @quote.ident("\{n.key_name}_key")
    let key_str = @quote.string(n.key_name)
    let ty_tpl = @quote.ty(n.ty)
    let tpl = @quote.items(
        "pub let $key_ident : @moondi.Key[$T] = @moondi.key($name)",
      )
      .set("key_ident", key_ident)
      .set("T", ty_tpl.render())
      .set("name", key_str)
    out.push(tpl.render())
  }
  let mut body = "@moondi.Module::new()"
  for n in nodes {
    let args = n.deps.map(d => "scope[\{d}_key]").join(", ")
    let call_expr = if args == "" {
      "\{n.fn_name}()"
    } else {
      "\{n.fn_name}(\{args})"
    }
    body = "\{body}.provide(\{n.key_name}_key, scope => \{call_expr}, lifetime=\{n.lifetime})"
  }
  let mod_tpl = @quote.items(
    "pub fn generated_module() -> @moondi.Module { $body }",
  ).set("body", @quote.expr(body).render())
  out.push(mod_tpl.render())
  @quote.join(out)
}

///|
async fn main {
  @cli.run(DiGenerator::{ }, @env.args())
}
