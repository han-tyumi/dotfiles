# Routing reference

The owner's reference for the routing rows of `policy.toml`. No chat loads it; the routing
review reads it and changes nothing. A row changes only in the policy template, by the owner's
edit or by a dotfiles job the owner asked for. `upkeep.nu` and `doctor.nu` parse the Snapshot.
Prices are list dollars per million tokens.

## Snapshot

```toml
checked = 2026-12-23
orca = "1.4.328"
claude = "2.1.356 (Claude Code)"
ids = ["claude-haiku-5-5"]
series = ["local|claude|default|weekly", "local|claude|default|fableWeekly"]
[aliases]
opus = "claude-opus-5-6"
fable = "claude-fable-5-2"
sonnet = "claude-sonnet-5-6"
haiku = "claude-haiku-5-5"
[default_effort]
fable = { api = "high", claude_code = "medium" }
opus = { api = "medium", claude_code = "medium" }
sonnet = { api = "medium", claude_code = "medium" }
haiku = { api = "medium", claude_code = "medium" }
[prices]
fable = { input = 8, cache_write_5m = 10, cache_write_1h = 16, cache_read = 0.20, output = 40 }
opus = { input = 4, cache_write_5m = 5, cache_write_1h = 8, cache_read = 0.20, output = 20 }
sonnet = { input = 2, cache_write_5m = 2.50, cache_write_1h = 4, cache_read = 0.10, output = 10 }
haiku = { input = 0.10, cache_write_5m = 0.125, cache_write_1h = 0.20, cache_read = 0.01, output = 0.50 }
haiku_long = { input = 0.50, cache_write_5m = 0.625, cache_write_1h = 1, cache_read = 0.05, output = 2.50 }
[rates]
fable_weight = 2
[pages]
model_config = "https://code.claude.com/docs/en/model-config.md"
models = "https://platform.claude.com/docs/en/models/overview.md"
pricing = "https://platform.claude.com/docs/en/about-claude/pricing.md"
```

`haiku_long` is Haiku's price for a prompt over 100,000 tokens. A Haiku row names
`claude-haiku-5-5`. A Haiku worker ends its turn without `worker_done`, so no worker row uses it.

## What each effort level means

| | Fable 5.2 | Opus 5.6 | Sonnet 5.6 | Haiku 5.5 |
|---|---|---|---|---|
| Official start | "Start at `high`" on the API; "`medium`, then `high`" for planning and major refactors | "Start with `medium`, the default." | "Start with `medium`, the default." | "Start with `medium` for most work, including agentic coding." |
| `low` | "quick back-and-forth, well-specified tasks, and high-volume workloads"; ends turns early more often | "Use `low` where quality holds." | "the model uses fewer tokens but checks its work less"; "often still gives better results than Claude Sonnet 5.5" | may "skip a search, stop early, or skip a check" in long agent prompts |
| `medium` | "interactive coding, chat, and everyday knowledge work" | at "`low` or `medium` effort, Claude Opus 5.6 occasionally skips steps and miscalculates" when asked for only a number | the default; "cost around 10 percent more at default levels in Claude Code" than 5.5 | "sometimes reports a code change as done without running a check" |
| `high` | "You get most of the capability gain when using `high` effort." | "Use a higher level where the gain in quality is worth the cost." | "If `medium` isn't enough, try `high` and `xhigh` before `max`" | "knowledge work, longer agent tasks, and strict instruction following" |
| `xhigh` | "your hardest long-running coding and agentic work where you've measured a gain" | as `high`; "at `xhigh` or `max` effort, start at 64,000" max_tokens | as `high`; "Long coding tasks occasionally reach the limit at `high` and `xhigh` too." | only on a measured gain |
| `max` | for "the rare task where time and tokens don't matter" | as `xhigh` | "can use many more tokens for no gain"; can "keep searching until the request ends with a context overflow error" | as `xhigh` |

## Sources

| # | Source | Check |
|---|---|---|
| 1 | https://code.claude.com/docs/en/model-config.md: aliases, default efforts, fallback | Each model release; monthly by script |
| 2 | https://claude.dev/blog/which-claude-model-should-you-build-with/ | Each model release |
| 3 | https://platform.claude.com/docs/en/build-with-claude/effort.md | Each model release |
| 4 | https://platform.claude.com/docs/en/about-claude/models/optimizing-for-cost-and-intelligence.md | Each model release |
| 5 | The prompting guides under https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/ (`prompting-claude-fable-5-2.md`, `-opus-5-6.md`, `-sonnet-5-6.md`, `-haiku-5-5.md`) | Each model release; when a row shows the symptom |
| 6 | https://platform.claude.com/docs/en/models/overview.md and https://platform.claude.com/docs/en/about-claude/pricing.md | Monthly by script |
| 7 | https://support.claude.com/en/articles/15424964-claude-fable-models-on-your-plan, https://support.claude.com/en/articles/11145838-use-claude-code-with-your-pro-max-or-ultra-plan, https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work | Monthly; when a limit message changes |
| 8 | https://code.claude.com/docs/en/errors.md and https://code.claude.com/docs/en/costs.md | With 1 |
| 9 | https://claude.dev/blog/what-a-task-costs-on-opus-5-5/, https://claude.dev/blog/spending-your-effort/, https://claude.com/resources/articles/claude-model-and-effort-level-in-claude-code, https://claude.dev/blog/solving-code-review-at-anthropic/, https://claude.dev/blog/how-the-claude-code-team-thinks-about-verification/, https://claude.dev/blog/unhobbling-agent-harnesses/ | When a new post appears |
| 10 | https://artificialanalysis.ai/agents/coding-agents/claude-code | Each model release; quarterly; never across index versions |
| 11 | https://artificialanalysis.ai/leaderboards/models | Quarterly |
| 12 | https://review-bench.ai/ | January 2027 |
| 13 | https://metr.org/blog/2026-11-20-q4-2026-capability-update/ | When a new update appears |

## When the table is revisited

`upkeep.nu detect --kind routing` prints "routing: review due" when an alias resolves to another id (T1), a default effort (T2) or a price (T3) differs from the Snapshot, a usage series appears or goes (T4), the same routing-fit flag is in two Monday files in a row (T5), `orca --version` or `claude --version` differs from the plumbing proof (T6), or ninety days pass since `checked` (T7). It never edits the policy.

Routing-fit flags, each a digest line and a proposal, never a change: over four weeks, an implement row with an escalation or a second `changes` verdict in 30% of at least ten jobs (two in any five under ten jobs); two effort failures or two model failures in ten jobs; a review row with two escaped defects, or two `must` findings later refuted in ten reviews; any run off-row, once; the lead with two in ten jobs escalated or reclassified upward; the factory's Fable dollars at list price over a quarter of the weekly Fable allowance (the owner's rate lives only in the policy). A row that looks too strong gets a paired trial one notch down, never a direct change.

## Review

Read this file, the `[routing.*]`, `[lead]` and `[runs]` tables of `~/.config/orca-factory/policy.toml` and the newest four `.md` tables in `~/.local/state/orca-factory/routing-fit`. Fetch the pages of sources 1 to 6 by public URL only, with no repo, owner or host name in any request. Return keep or change for each row, each with the quoted sentence and its source, and a refreshed Snapshot block.
