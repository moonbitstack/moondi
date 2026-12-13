///|
/// Dependency lifetime hierarchy (`Singleton < Scoped < Transient`).
/// Lower-rank bindings must never capture higher-rank bindings.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum Lifetime {
  Singleton
  Scoped
  Transient
}

///|
/// Pure rank function usable in both runtime checks and `.mbtp` proofs.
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
  Default
  Named(String)
  Tagged(String)
}

///|
/// Errors raised during static graph validation, dependency resolution, or lifecycle hooks.
#non_exhaustive
#derive(@debug.Debug)
pub(all) suberror DiError {
  MissingBinding(key~ : String, loc~ : SourceLoc)
  CircularDependency(chain~ : Array[String], loc~ : SourceLoc)
  CaptiveDependency(
    holder~ : String,
    holder_life~ : Lifetime,
    captive~ : String,
    captive_life~ : Lifetime,
    loc~ : SourceLoc,
  )
  AsyncInSyncResolve(key~ : String, loc~ : SourceLoc)
  HookFailed(phase~ : String, key~ : String, cause~ : Error)
}

///|
pub impl Show for DiError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}
