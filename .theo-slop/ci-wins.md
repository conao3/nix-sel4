# CI execution time

One low-risk opportunity in `.github/workflows/ci.yml` is to group PR runs by workflow and PR number and cancel superseded PR runs. Keep master runs independent. Both Linux jobs have 3600 s timeouts. For a stale run with 180 s of check work and 60 s of ARM work remaining, cancellation saves up to 240 runner-seconds less shutdown overhead. This is a worked example excluding queue time. With no overlap the saving is 0 s. Actual savings are unmeasured.

The scheduled and manual macOS workflow already cancels by ref and has a 60 minute timeout. The three SDK targets use distinct host archives. The all-systems check evaluates additional hosts with --no-build. Neither workflow forces one job, compiles CI tooling from source or configures a persistent project cache. The SDK is prebuilt. No cache benefit is quantified. Both action references use release tags matching actions.lock.

WORKFLOW_ACTIONS_LOCK_NEEDED: no
