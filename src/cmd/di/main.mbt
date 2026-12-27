///|
fn build_spec() -> @mooncli.Spec {
  @mooncli.Spec::of(
    "moondi",
    version="0.3.0",
    about="Compile-time #di.* DAG validator, graph exporter, and StaticApp code generator.",
    flags=[
      @mooncli.FlagSpec::of(
        "check",
        long="check",
        about="Validate graph or verify generated output is up to date",
      ),
      @mooncli.FlagSpec::of(
        "dump_dot",
        long="dump-dot",
        about="Print Graphviz DOT dependency graph",
      ),
      @mooncli.FlagSpec::of(
        "dump_mermaid",
        long="dump-mermaid",
        about="Print Mermaid flowchart TD dependency graph",
      ),
      @mooncli.FlagSpec::of(
        "dump_json",
        long="dump-json",
        about="Print JSON dependency graph",
      ),
      @mooncli.FlagSpec::of(
        "dump_proof",
        long="dump-proof",
        about="Print .mbtp topological rank proof predicates",
      ),
      @mooncli.FlagSpec::of(
        "static",
        long="static",
        about="Emit zero-hash-lookup StaticApp alongside dynamic Module",
      ),
    ],
    options=[
      @mooncli.OptSpec::of(
        "output",
        short='o',
        long="output",
        about="Write generated MoonBit wiring source to path",
      ),
      @mooncli.OptSpec::of(
        "dir",
        short='C',
        long="dir",
        about="Base directory for resolving relative paths",
      ),
      @mooncli.OptSpec::of(
        "proof_out",
        long="proof-out",
        about="Write generated .mbtp topology proof to path",
      ),
    ],
    positionals=[
      @mooncli.ArgSpec::of(
        "inputs",
        about="MoonBit source files with #di.* annotations",
        required=true,
        multiple=true,
      ),
    ],
  )
}

///|
fn resolve_path(dir : String?, path : String) -> String {
  let abs = path.has_prefix("/") ||
    path.has_prefix("\\") ||
    (path.length() > 1 && path.get_char(1) is Some(':'))
  match dir {
    Some(d) if !abs => "\{d}/\{path}"
    _ => path
  }
}

///|
async fn main {
  let raw_args = @env.args()
  let argv : Array[String] = []
  for i in 1..<raw_args.length() {
    argv.push(raw_args[i])
  }
  let spec = build_spec()
  match spec.parse(argv[:]) {
    Help(text) | Version(text) => println(text)
    Complete(items) =>
      for c in items {
        println(c.value)
      }
    Run(res) => {
      let dir = res.get_string("dir")
      let inputs = res.get_strings("inputs").map(p => resolve_path(dir, p))
      let sources : Array[(String, String)] = []
      for p in inputs {
        sources.push((p, @fs.read_file(p).text()))
      }
      let graph = @codegen.analyze_sources(sources)
      let dump_dot = res.flag("dump_dot")
      let dump_mermaid = res.flag("dump_mermaid")
      let dump_json = res.flag("dump_json")
      let dump_proof = res.flag("dump_proof")
      if dump_dot {
        println(graph.to_dot())
      }
      if dump_mermaid {
        println(graph.to_mermaid())
      }
      if dump_json {
        println(graph.to_graph_json())
      }
      if dump_proof {
        println(@codegen.render_topo_proof(graph))
      }
      if res.get_string("proof_out") is Some(pout) {
        @fs.write_file(
          resolve_path(dir, pout),
          @codegen.render_topo_proof(graph),
        )
      }
      let check_mode = res.flag("check")
      let emit_static = res.flag("static")
      if res.get_string("output") is Some(out_raw) {
        let out_path = resolve_path(dir, out_raw)
        let generator = @codegen.DiGenerator::new(emit_static~)
        let rendered = @gen.render(generator, sources)
        @gen.verify_generated_source(rendered, file=out_path)
        if check_mode {
          let current = if @fs.exists(out_path) {
            @fs.read_file(out_path).text()
          } else {
            ""
          }
          if @cli.normalize_lf(current) != @cli.normalize_lf(rendered) {
            fail("\{out_path} is out of date with its inputs")
          }
        } else {
          @fs.write_file(out_path, rendered)
        }
      } else if check_mode &&
        !dump_dot &&
        !dump_mermaid &&
        !dump_json &&
        !dump_proof {
        println("moondi: ok (\{graph.nodes.length()} bindings)")
      }
    }
  }
}
