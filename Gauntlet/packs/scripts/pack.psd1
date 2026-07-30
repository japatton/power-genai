@{
    name        = 'scripts'
    description = 'Spec-driven script generation: merge, reconcile, analyse, walk, parse, normalise.'
    # Spec ids resolve to specs\<id>.md and cases\<id>.psd1. Ordered easiest-first, so a run that
    # stops early still says something useful about where the model's ceiling sits.
    specs       = @(
        '01-csvmerge'      # union columns across differing headers, 4 exit codes
        '02-reconcile'     # tolerant one-to-one matching; [decimal] vs [double] on the boundary
        '03-sessionize'    # out-of-order input, inclusive idle limit, nearest-rank percentiles
        '04-treewalk'      # symlink loop; needs a visited set SEEDED with the root
        '05-configparse'   # two cycle detectors + exact diagnostics; 0/10 on the dev model
        '06-normalize'     # case-sensitive keys and ordinal ordering
    )
}
