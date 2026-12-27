///|
/// Governance configuration for `Container` startup/shutdown timeouts, static checks,
/// override policy, and maximum dependency resolution depth.
///
/// Merged across `Preset < ContainerConfig < Flat` precedence layers via `@moonknob.Merge`.
#derive(Eq, @debug.Debug)
pub(all) struct ContainerConfig {
  /// Maximum milliseconds allowed per `on_start` hook (`0` disables timeout).
  start_timeout_ms : Int32
  /// Maximum milliseconds allowed per `on_stop` hook (`0` disables timeout).
  stop_timeout_ms : Int32
  /// Whether `Container::of_with` runs static `Module::check` before building.
  strict_check : Bool
  /// Whether `with_override` and `with_value` are permitted on this container.
  allow_override : Bool
  /// Maximum nested dependency resolution stack depth (`0` disables the limit).
  max_depth : Int32
}

///|
/// Construct the default `ContainerConfig` preset (`start_timeout_ms=30000`,
/// `stop_timeout_ms=15000`, `strict_check=true`, `allow_override=true`, `max_depth=64`).
pub fn ContainerConfig::default() -> ContainerConfig {
  {
    start_timeout_ms: 30_000,
    stop_timeout_ms: 15_000,
    strict_check: true,
    allow_override: true,
    max_depth: 64,
  }
}

///|
/// Default implementation returning `ContainerConfig::default()`.
pub impl Default for ContainerConfig with fn default() {
  ContainerConfig::default()
}

///|
/// Construct a `ContainerConfig` overriding selected fields on top of the default preset.
pub fn ContainerConfig::new(
  start_timeout_ms~ : Int32 = 30_000,
  stop_timeout_ms~ : Int32 = 15_000,
  strict_check~ : Bool = true,
  allow_override~ : Bool = true,
  max_depth~ : Int32 = 64,
) -> ContainerConfig {
  {
    start_timeout_ms,
    stop_timeout_ms,
    strict_check,
    allow_override,
    max_depth,
  }
}

///|
/// Merge two `ContainerConfig` records field-by-field using `@moonknob.Merge`.
pub impl @moonknob.Mergeable for ContainerConfig with fn merge_into(
  self,
  extra,
  merge,
  prefix,
) {
  {
    start_timeout_ms: merge.pick(
      @moonknob.Merge::scoped_name(prefix, "start_timeout_ms"),
      self.start_timeout_ms,
      Some(extra.start_timeout_ms),
    ),
    stop_timeout_ms: merge.pick(
      @moonknob.Merge::scoped_name(prefix, "stop_timeout_ms"),
      self.stop_timeout_ms,
      Some(extra.stop_timeout_ms),
    ),
    strict_check: merge.pick(
      @moonknob.Merge::scoped_name(prefix, "strict_check"),
      self.strict_check,
      Some(extra.strict_check),
    ),
    allow_override: merge.pick(
      @moonknob.Merge::scoped_name(prefix, "allow_override"),
      self.allow_override,
      Some(extra.allow_override),
    ),
    max_depth: merge.pick(
      @moonknob.Merge::scoped_name(prefix, "max_depth"),
      self.max_depth,
      Some(extra.max_depth),
    ),
  }
}

///|
/// Resolve a `ContainerConfig` across `Preset < ContainerConfig < Flat` layers
/// using `@moonknob.Merge` with clash arbitration.
#callsite(autofill(loc))
pub fn ContainerConfig::resolve(
  base~ : ContainerConfig = ContainerConfig::default(),
  config? : ContainerConfig,
  start_timeout_ms? : Int32,
  stop_timeout_ms? : Int32,
  strict_check? : Bool,
  allow_override? : Bool,
  max_depth? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ContainerConfig] = Ignore,
  loc~ : SourceLoc,
) -> ContainerConfig {
  let cur = match config {
    Some(c) => c
    None => base
  }
  let merge = @moonknob.Merge::new(wins)
  let merged : ContainerConfig = {
    start_timeout_ms: merge.pick(
      "start_timeout_ms",
      cur.start_timeout_ms,
      start_timeout_ms,
    ),
    stop_timeout_ms: merge.pick(
      "stop_timeout_ms",
      cur.stop_timeout_ms,
      stop_timeout_ms,
    ),
    strict_check: merge.pick("strict_check", cur.strict_check, strict_check),
    allow_override: merge.pick(
      "allow_override",
      cur.allow_override,
      allow_override,
    ),
    max_depth: merge.pick("max_depth", cur.max_depth, max_depth),
  }
  merge.settle(clash, cur, merged, "moondi.ContainerConfig", loc~)
}

///|
/// Resolve a `ContainerConfig` while recording field-level `@moonknob.Provenance`.
#callsite(autofill(loc))
pub fn ContainerConfig::resolve_traced(
  base~ : ContainerConfig = ContainerConfig::default(),
  config? : ContainerConfig,
  start_timeout_ms? : Int32,
  stop_timeout_ms? : Int32,
  strict_check? : Bool,
  allow_override? : Bool,
  max_depth? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ContainerConfig] = Ignore,
  loc~ : SourceLoc,
) -> (ContainerConfig, @moonknob.Provenance) {
  let (cur, base_origin) = match config {
    Some(c) => (c, @moonknob.Origin::here_record(loc~))
    None => (base, @moonknob.Origin::Preset)
  }
  let prov = @moonknob.Provenance::new()
  let merge = @moonknob.Merge::new(wins)
  let merged : ContainerConfig = {
    start_timeout_ms: merge.pick_traced(
      prov,
      "start_timeout_ms",
      cur.start_timeout_ms,
      base_origin,
      start_timeout_ms,
      @moonknob.Origin::here_flat("start_timeout_ms", loc~),
    ),
    stop_timeout_ms: merge.pick_traced(
      prov,
      "stop_timeout_ms",
      cur.stop_timeout_ms,
      base_origin,
      stop_timeout_ms,
      @moonknob.Origin::here_flat("stop_timeout_ms", loc~),
    ),
    strict_check: merge.pick_traced(
      prov,
      "strict_check",
      cur.strict_check,
      base_origin,
      strict_check,
      @moonknob.Origin::here_flat("strict_check", loc~),
    ),
    allow_override: merge.pick_traced(
      prov,
      "allow_override",
      cur.allow_override,
      base_origin,
      allow_override,
      @moonknob.Origin::here_flat("allow_override", loc~),
    ),
    max_depth: merge.pick_traced(
      prov,
      "max_depth",
      cur.max_depth,
      base_origin,
      max_depth,
      @moonknob.Origin::here_flat("max_depth", loc~),
    ),
  }
  let settled = merge.settle(clash, cur, merged, "moondi.ContainerConfig", loc~)
  (settled, prov)
}

///|
/// Return the `@moonknob.KnobSchema` describing every knob on `ContainerConfig`.
pub fn ContainerConfig::schema() -> @moonknob.KnobSchema {
  @moonknob.KnobSchema::new([
    @moonknob.KnobMeta::new(
      "start_timeout_ms",
      type_name="Int32",
      default_repr="30000",
      doc="Maximum milliseconds per on_start hook (0 disables).",
    ),
    @moonknob.KnobMeta::new(
      "stop_timeout_ms",
      type_name="Int32",
      default_repr="15000",
      doc="Maximum milliseconds per on_stop hook (0 disables).",
    ),
    @moonknob.KnobMeta::new(
      "strict_check",
      type_name="Bool",
      default_repr="true",
      doc="Run static Module::check before building the container.",
    ),
    @moonknob.KnobMeta::new(
      "allow_override",
      type_name="Bool",
      default_repr="true",
      doc="Allow with_override / with_value test doubles.",
    ),
    @moonknob.KnobMeta::new(
      "max_depth",
      type_name="Int32",
      default_repr="64",
      doc="Maximum dependency resolution nesting depth (0 disables).",
    ),
  ])
}

///|
/// Register a `@moonknob` configuration record as a `Singleton` binding, optionally
/// also binding its `@moonknob.Provenance` under `prov_key`.
#callsite(autofill(loc))
pub fn[C] Module::provide_config(
  self : Module,
  k : Key[C],
  cfg : C,
  prov_key? : Key[@moonknob.Provenance],
  provenance? : @moonknob.Provenance,
  loc~ : SourceLoc,
) -> Module {
  let out = self.provide(k, _ => cfg, lifetime=Singleton, loc~)
  match prov_key {
    Some(pk) => {
      let prov = provenance.unwrap_or(@moonknob.Provenance::new())
      out.provide(pk, _ => prov, lifetime=Singleton, loc~)
    }
    None => out
  }
}
