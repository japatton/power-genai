@{
    name        = 'scripts'
    description = 'Spec-driven script generation: merge, reconcile, analyse, walk, parse, normalise.'
    # Spec ids resolve to specs\<id>.md and cases\<id>.psd1. Ordered easiest-first, so a run that
    # stops early still says something useful about where the model's ceiling sits.
    specs       = @('01-csvmerge')
}
