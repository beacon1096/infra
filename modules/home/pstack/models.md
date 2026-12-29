# pstack model configuration. One line per role. Delete a line to fall back to the skill default.
# `inherit-parent` or `auto` as a value: the role runs on the parent chat model (omit the subagent `model` and spawn a general-purpose subagent). Alias entries in a panel list still count toward its fan-out.
# Subagent dispatch gate: before spawning any subagent (`Task`, `subagent`, `invoke_subagent`, `spawn_agent`, `Agent`, or `swarm`), pause and ask the user to confirm the target role, model, and task scope first unless the user explicitly authorized subagent dispatch in the current request. This requirement overrides poteto-mode's default autonomous subagent dispatch (`Just do it` and `Never Block on the Human`).
# defaults: 3
# budget: large (xhigh)
feature, refactoring: inherit-parent
bug-fix: inherit-parent
perf-issue: inherit-parent
hillclimb: inherit-parent
judgment and prose: inherit-parent
arena runners: inherit-parent, inherit-parent, inherit-parent
arena cross-judge pool: inherit-parent
swarm workers: inherit-parent
interrogate reviewers: inherit-parent, inherit-parent, inherit-parent
