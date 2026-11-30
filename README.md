# piwright.nvim

Piwright is a Neovim coding coach that helps you think through your code without writing it for you. It asks guiding questions, gives staged hints, reviews your files on request or on save, and quotes official documentation, while never editing your buffers or supplying fixes for your file.

## Requirements

- Neovim 0.10+ (0.11+ recommended)
- `curl`
- `SUBQ_API_KEY` set in your environment with access to SubQ Savant

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "clogginsdev/piwright",
  config = function()
    require("piwright").setup()
  end,
}
```

You can display the current coach status in your statusline with `require("piwright").status()`.

## Setup defaults

```lua
require("piwright").setup({
  sidebar = { position = "right", width = 0.33 },
  border = "none",
  float_title = "padded",
  model = "subq-savant-1.4",
  model_name = "SubQ Savant",
  guard_model = "subq-snap-1.2",
  base_url = "https://api.subq.ai/v1",
  api_key_env = "SUBQ_API_KEY",
  reasoning_effort = nil,
  timeout_seconds = 30,
  retry_seconds = 20,
  guard = { enabled = true, threshold = 0.5, max_regenerations = 2 },
  review = { every_nth_save = 2, max_visible = 3 },
  keymaps = true,
  check_on_startup = true,
  user_name = nil,
})
```

## Keymaps

Enabled when `keymaps = true`. Quickfix navigation uses Neovim's built-in `]q` and `[q`.

| Mode | Key | Action |
| --- | --- | --- |
| `n` | `<leader>pp` | Toggle sidebar |
| `n` | `<leader>ph` | Open help-type picker |
| `n` | `<leader>pn` | Next hint or step |
| `n` | `<leader>pb` | Previous hint or step |
| `n` | `<leader>pr` | Review current file |
| `n` | `<leader>pe` | Explain with a docs example |
| `n` | `<leader>ps` | Mark Coach Review comment on cursor line as solved |
| `n` | `<leader>pd` | Dismiss Coach Review comment on cursor line |
| `n` | `<leader>pw` | Open Coach Review explanation float on cursor line |
| `x` | `<leader>pa` | Ask about visual selection in float |
| `x` | `<leader>pA` | Ask about visual selection in sidebar |

Inside the sidebar and floats: `q` closes, `r` retries or re-reviews, and `<C-c>` stops an in-flight request.

## Commands

`:Piwright <subcommand>` supports:

`toggle`, `pick`, `ask`, `ask_sidebar`, `next`, `back`, `review`, `example`, `solved`, `dismiss`, `why`, `history`, `stop`, `retry`.

## Health check

Run `:checkhealth piwright` to verify `curl`, `SUBQ_API_KEY`, Neovim version, and access to the configured model.

## How it stays code-free

Every request sends system instructions forbidding code or fixes for your file, and direct requests to write code are caught locally with:

> I won't write it for you. It sticks much better when the code is yours, and you're close.

Before any model reply is displayed, Piwright checks it with SubQ Snap (`guard_model`). If Snap detects code meant for your file, Piwright regenerates the answer up to `guard.max_regenerations` times and holds the reply back if it still contains code.

Because of this check, a reply shows up once it is complete and checked. While it arrives, the sidebar winbar shows a spinner with "thinking" or "streaming".

## Layout

- `lua/piwright/init.lua` — setup, `:Piwright` command, keymaps, autocmds, startup check, and status export.
- `lua/piwright/config.lua` — default options and `setup()` merge.
- `lua/piwright/highlights.lua` — highlight group definitions (`default = true`).
- `lua/piwright/subq.lua` — HTTP adapter for SubQ chat, structured JSON, models, and Snap decisions.
- `lua/piwright/sse.lua` — pure server-sent-events parser for streaming replies.
- `lua/piwright/prompts.lua` — system prompt and cache-friendly message list builder.
- `lua/piwright/guard.lua` — SubQ Snap no-code guardrail and regeneration loop.
- `lua/piwright/decline.lua` — detects code-writing requests and formats the decline reply.
- `lua/piwright/hints.lua` — hint level progression state (question, concept, where to look).
- `lua/piwright/steps.lua` — getting-started step list state.
- `lua/piwright/chat.lua` — thread state, streaming turns, guarded JSON calls, stop, and offline retry.
- `lua/piwright/sidebar.lua` — right sidebar transcript and input windows, rendering, and spinner.
- `lua/piwright/picker.lua` — help-type picker using `vim.ui.select`.
- `lua/piwright/ask.lua` — highlight-to-ask floating window anchored to the selection.
- `lua/piwright/history.lua` — persists and loads past threads in `stdpath("data")/piwright/history.json`.
- `lua/piwright/review.lua` — on-request file review rendered to the sidebar and quickfix list.
- `lua/piwright/coach.lua` — on-save Coach Review ghost comments, stale tracking, dismiss, and re-check.
- `lua/piwright/coach_float.lua` — floating explanation and re-check window for Coach Review comments.
- `lua/piwright/quickfix.lua` — builds and sets quickfix lists.
- `lua/piwright/status.lua` — short statusline string helper.
- `lua/piwright/health.lua` — `:checkhealth piwright` checks.

## Tests

```sh
nvim --headless -l tests/run.lua
```
