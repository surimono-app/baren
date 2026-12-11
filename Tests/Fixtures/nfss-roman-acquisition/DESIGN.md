# Roman font acquisition boundaries

The original format exposes the two stock roman shape programs before loading a document class. Baren retains those control meanings without converting its existing callback-free stock resolver into a declared-font resolver. An acquired roman instance retains the regular or bold Page IR face only when both the physical TFM and selected size equal the existing stock selection. A redefined declaration that selects a different TFM or physical size keeps the explicit declared face.

The body adapter checks the live family and shape programs against the declarations used for extraction. A package may wrap the public loader and perform local or global assignments, messages, or `aftergroup` actions. Changing the requested font, extractor, family setup, continuation, or conditional context remains an explicit boundary instead of discarding its effects.

The roman family setup may retain hyphenchar 45. It may not change a shared roman font's existing hyphen policy. The existing typewriter boundary that redirects cmtt to cmr while assigning hyphenchar -1 therefore remains unsupported.

A numeric size is insufficient to form every generated TFM name. The original `gen` function appends the current textual size. Nearest-size substitution changes that local size to the chosen declaration. The subsequent TeX filename scan discards an explicit extension and supplies `.tfm`; `cmr9.00` therefore loads `cmr9`. This filename operation does not merge the two NFSS request keys.


## Deferred literal series requests

The supported series requests append their original literal tokens to `delayed@f@adjustment`; they do not eagerly assign `f@series`. Selection saves the current series and shape, executes the retained merge and normalization macros on the ordinary input stack, then opens the separate `maybe@load@fontshape` group. That group restores local loader assignments and executes `aftergroup` actions before cache pickup. A missing shape remains unsupported; the adapter does not silently omit the fallback merge.

The retained helpers execute their observable `reserved@a`, `in@@`, and token-register assignments. `series@check@toks` uses the pinned format's register 15 without changing its allocation counter. A changed merge program, rule, normalization helper, continuation, or current request is rejected. Mixed shape/series-default declarations and nonliteral requests remain outside this scope.

The selection entry rejects pending `afterassignment`; every acquisition continuation also checks for a newly pending assignment. Nonzero `globaldefs` is rejected both before the staged operation and after live callbacks. The existing private-continuation scanner guard remains active through all stages. Running page material reaches its changed-loader guard before dispatching to the deferred-series path.

Native construction of the retained delayed program charges every copied body token to the existing cumulative 5,000,000-token limit and checks the job deadline. The execution, allocation, and nesting limits are unchanged.
