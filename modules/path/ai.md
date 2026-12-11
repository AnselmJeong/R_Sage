Use this analysis when the user has several observed variables (often a small sample, 0/1 or count variables, or patients/sites with repeated rows) and asks how they are causally connected, whether a hypothesised path model / DAG / mediation model holds, which covariates to use, or whether an effect of X on Y is direct or goes through other variables. The default engine follows the piecewiseSEM (psem) workflow: missing arrows are tested, included arrows are estimated, and what was decided before and after seeing the data is kept apart to the end. Prefer it to writing piecewiseSEM or lavaan code with run_r.

Step 0: the study type, before anything else

- Ask the user which kind of analysis this is and set `workflow.type`: "confirmatory" (one DAG fixed before seeing the data), "alternatives" (several competing DAGs fixed before seeing the data) or "exploratory" (the graph is built from the data; results are hypotheses for the next study). Never upgrade an exploratory analysis to confirmatory after looking at the data.
- `workflow.alpha` ("0.05" default) is the rejection rule for Fisher's C. `workflow.recorded` is where and when the plan was written down (e.g. "2026-12-01 analysis plan"); ask for it in confirmatory work.

Step 1: the DAG (`paths`, model A)

- Each row `{from, type, to, origin, reason}`. `type`: "regression" (arrow), "covariance" (correlated error a %~~% b: two measurements of the same phenomenon, a likely unmeasured common cause, or an exogenous pair whose association is taken for granted), "independent" (⊥: an exogenous pair whose independence is a hypothesis; tested and added to Fisher's C because psem leaves exogenous pairs out). `origin`: "prior" or "posthoc" (added after a rejection). `reason`: time order first, then mechanism, then earlier studies. Ask the user for reasons; the module warns about arrows without one.
- The module counts k = V(V-1)/2 - A - E and compares it with the psem basis set. k = 0 means a saturated model with nothing to test; tell the user that a hypothesis must leave some arrows out.
- Tiers (`variables.background` ... `variables.outcome`) are optional for confirmatory work (they place the figure and orient modification suggestions); exploratory saturated/learned graphs need them.

Step 2: regressions

- `families: [{variable, family}]` with "auto" (logistic for 0/1, linear otherwise), "gaussian", "binomial", "poisson", "negbin". Set counts explicitly. `variables.cluster` adds a random intercept per patient/site to every equation (lme4) and makes the bootstrap resample whole clusters.
- All equations use the same complete cases; the module reports the dropout and the characteristics of dropped rows.

Steps 3-4: verdict and branch

- Not rejected (4A): every included arrow stays, even with an interval containing 0; coefficients and effects follow. Say "the data do not contradict the hypothesis", never "the model is confirmed": weak power and equivalent DAGs also pass.
- Rejected (4B): report the rejection and the broken claims (`claims` table, flagged rows) as a confirmatory result; coefficients are withheld. The "broken" hint card has buttons that reopen the graph as exploratory with one link added (direction from the tiers, else a correlated error). Removing more arrows never fixes a rejection.
- Alternatives (4C): `alternatives: [{model: "B" | "C" | "D", change: "add" | "remove", from, type, to}]` describe each candidate as changes to model A. Rejected candidates drop out; the rest are ranked by log-likelihood AICc (ΔAICc < 2 indistinguishable, 4-7 less supported, >= 10 hardly supported) with Akaike weights; coefficients are those of the best candidate. Equal AIC suggests equivalent DAGs; direction must then come from outside the data.

Steps 5-6: estimates and exploration

- `coefficients`: estimate, 95% interval, p, standardized coefficient, "검출" / "검출 안 됨" and the minimum detectable effect (about 1.96 x SE) for undetected paths. Never call an undetected path "absent", and avoid "certain paths".
- `focus.exposure` / `focus.outcome` give Wright's direct, path-specific indirect and total effects with bootstrap intervals (`estimation.bootstrap`, default 1000), the covariate guide and a regression button. Products of logistic/log coefficients are not probability-scale indirect effects (suggest counterfactual mediation if one number is needed); a correlated error on the route blocks a mediation reading; in observational data prefer "association".
- Exploratory with `structure.source: "saturated"`: the saturated estimates are the main result; the simplified model (paths whose 95% interval excludes 0) is a consistency check, not a test; `simplification` shows how often each path is selected across bootstrap resamples (near 50% = undecidable with these data). `confirm: {enabled: true}` simplifies on one random part and tests the simplified model on the held-out part, which is a genuine test. "learned" uses bnlearn under the tiers; "specified" is a modified path list (6A) and shows the fit before and after the post-hoc paths.

Reporting (step 7)

- Use the `report_text` table: methods and results sentences for the chosen study type and the figure caption ("paths not shown were omitted by hypothesis and checked by d-separation"). In the figure, solid lines with numbers are detected paths, dashed lines included but undetected paths, purple lines post-hoc paths. Never report only the paths whose intervals exclude 0.
- Quote numbers from `verdict` (Fisher's C, df, p), `claims`, `coefficients`, `effects`, `comparison`, `simplification`.

Other engine

- `estimation.engine: "lavaan"` keeps the earlier covariance-based engine (fit indices CFI/RMSEA, FIML for missing data, Bayesian blavaan, modification indices). Use it when key variables are multi-item constructs or the user explicitly asks for lavaan.

Not in this version (say so): GAM / nonlinear smooths and permutation tests (pwSEM), multi-group psem, latent variables, cyclic models.
