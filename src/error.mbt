///|
/// Dependency lifetime hierarchy (`Singleton < Scoped < Transient`).
/// Lower-rank bindings must never capture higher-rank bindings.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum Lifetime {
  /// One instance per container, cached across every scope.
  Singleton
  /// One instance per scope (request, task, or test case).
  Scoped
  /// A fresh instance on every resolution, never cached.
  Transient
}

///|
/// Rank of a lifetime in the hierarchy: `Singleton` is 0, `Scoped` is 1, `Transient` is 2.
/// `life` is the lifetime to classify; usable in both runtime checks and `.mbtp` proofs.
#proof_pure
pub fn lifetime_rank(life : Lifetime) -> Int32 {
  match life {
    Singleton => 0
    Scoped => 1
    Transient => 2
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
}

///|
/// Formats the error with its structured fields and source location.
pub impl Show for DiError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}
