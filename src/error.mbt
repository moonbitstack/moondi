///|
/// Dependency lifetime hierarchy (`Singleton < Scoped < Transient`).
/// Lower-rank bindings must never capture higher-rank bindings.
///
/// Use `Custom(rank~, name~)` for arbitrary multi-level nested scopes such as
/// `Singleton(0) < Tenant(1) < Request(2) < Step(3) < Transient`.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum Lifetime {
  /// One instance per container, cached across every scope.
  Singleton
  /// One instance per scope (request, task, or test case).
  Scoped
  /// A fresh instance on every resolution, never cached.
  Transient
  /// Custom nested scope lifetime with explicit hierarchy `rank` and display `name`.
  Custom(rank~ : Int32, name~ : String)
}

///|
/// Rank of a lifetime in the hierarchy: `Singleton` is 0, `Scoped` is 1, `Transient` is 2.
/// `life` is the lifetime to classify; usable in both runtime checks and `.mbtp` proofs.
///
/// For `Custom(rank~, ..)`, negative ranks clamp to `0` so custom levels sit cleanly
/// inside the non-negative scope hierarchy.
#proof_pure
pub fn lifetime_rank(life : Lifetime) -> Int32 {
  match life {
    Singleton => 0
    Scoped => 1
    Transient => 2
    Custom(rank~, ..) => if rank < 0 { 0 } else { rank }
  }
}

///|
/// Human-readable lifetime name used in graph exports and diagnostics.
pub fn Lifetime::label(self : Lifetime) -> String {
  match self {
    Singleton => "Singleton"
    Scoped => "Scoped"
    Transient => "Transient"
    Custom(rank~, name~) => "\{name}(\{rank})"
  }
}

///|
/// Return whether a binding with `holder` lifetime would illegally capture a
/// dependency with `dep` lifetime.
///
/// `Transient` never caches instances and may depend on any lifetime; any cached
/// lifetime (`Singleton`, `Scoped`, or `Custom`) cannot capture `Transient` or a
/// higher-rank custom scope lifetime.
pub fn is_captive(holder : Lifetime, dep : Lifetime) -> Bool {
  match (holder, dep) {
    (Transient, _) => false
    (_, Transient) => true
    _ => lifetime_rank(holder) < lifetime_rank(dep)
  }
}

///|
/// Binding qualifier for distinguishing multiple providers of the same type.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum Qualifier {
  /// Unqualified binding; its diagnostic label is just the name.
  Default
  /// Named alternative (`name#tag`), typically for primary/secondary instances.
  Named(String)
  /// Tagged alternative (`name@tag`), typically for categories or feature flags.
  Tagged(String)
}

///|
/// Errors raised during static graph validation, dependency resolution, or lifecycle hooks.
#non_exhaustive
#derive(@debug.Debug)
pub(all) suberror DiError {
  /// No binding is registered for the requested key; `key` is the binding label and
  /// `loc` points at the declaration or resolution site.
  MissingBinding(key~ : String, loc~ : SourceLoc)
  /// A dependency edge closes a cycle; `chain` lists the labels along the loop and
  /// `loc` points at the binding that closes it.
  CircularDependency(chain~ : Array[String], loc~ : SourceLoc)
  /// A binding with a shorter-lived dependency would capture it (`holder_life` is longer
  /// lived than `captive_life`); `holder` and `captive` name both ends and `loc` points at
  /// the holder declaration.
  CaptiveDependency(
    holder~ : String,
    holder_life~ : Lifetime,
    captive~ : String,
    captive_life~ : Lifetime,
    loc~ : SourceLoc,
  )
  /// An async-only provider was resolved through the synchronous `Scope::get` path;
  /// `key` is the binding label and `loc` is the resolution site.
  AsyncInSyncResolve(key~ : String, loc~ : SourceLoc)
  /// A lifecycle hook failed during `phase` for binding `key`, wrapping the original `cause`.
  HookFailed(phase~ : String, key~ : String, cause~ : Error)
  /// A startup lifecycle hook exceeded `timeout_ms` before finishing.
  StartTimeout(hook~ : String, timeout_ms~ : Int32, loc~ : SourceLoc)
  /// A shutdown lifecycle hook exceeded `timeout_ms` before finishing.
  StopTimeout(hook~ : String, timeout_ms~ : Int32, loc~ : SourceLoc)
  /// Resolution nesting exceeded the configured `max_depth` limit.
  MaxDepthExceeded(
    key~ : String,
    depth~ : Int32,
    max_depth~ : Int32,
    loc~ : SourceLoc,
  )
  /// A container override was attempted while `allow_override` is `false`.
  OverrideForbidden(key~ : String, loc~ : SourceLoc)
  /// A binding requiring `required_rank` was resolved in a shallower `scope_rank`.
  ScopeRankMismatch(
    key~ : String,
    required_rank~ : Int32,
    scope_rank~ : Int32,
    loc~ : SourceLoc,
  )
}

///|
/// Formats the error with its structured fields and source location.
pub impl Show for DiError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// Maps every `DiError` variant into the unified `@moonward.ErrorClass` triad:
/// structural misconfigurations to `Refused`, timeout/depth bounds to `Exceeded`,
/// and hook runtime failures to `Broken`.
pub impl @moonward.ErrorClassified for DiError with fn error_class(self) {
  match self {
    MissingBinding(..)
    | CircularDependency(..)
    | CaptiveDependency(..)
    | AsyncInSyncResolve(..)
    | OverrideForbidden(..)
    | ScopeRankMismatch(..) => @moonward.ErrorClass::Refused
    StartTimeout(..) | StopTimeout(..) | MaxDepthExceeded(..) =>
      @moonward.ErrorClass::Exceeded
    HookFailed(..) => @moonward.ErrorClass::Broken
  }
}
