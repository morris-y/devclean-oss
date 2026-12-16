# Paused sessions (Orca panel)

Orca drops a tab from its agents list when the agent exits, so sessions paused by
`nap` vanished from view. This sidebar panel lists them
(minus ones running again) with a resume button. All judgment stays in nap: the worker only
runs `nap sessions --json` and `nap resume <id>`.

Install (Orca asks once for approval: it runs a Node worker under your account):

    orca plugin install ~/Projects/devclean/orca/paused --approve <fingerprint Orca prints>

Test: `orca plugin test . && orca plugin check .`
