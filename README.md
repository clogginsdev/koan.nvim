# koan.nvim

Koan is a Neovim coding coach that helps you think through your code without writing it for you. It asks guiding questions, gives staged hints, reviews your files on request or on save, and quotes official documentation, while never editing your buffers or supplying fixes for your file.

## Requirements

- Neovim 0.10+ (0.11+ recommended)
- `curl`
- `SUBQ_API_KEY` set in your environment with access to SubQ Savant

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "clogginsdev/koan.nvim",
  config = function()
    require("koan").setup()
  end,
}
```

You can display the current coach status in your statusline with `require("koan").status()`.

## Setup defaults

```lua
require("koan").setup({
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
  keymaps = {
    prefix = "<leader>p",
    toggle = "p",
    pick = "h",
    next = "n",
    back = "b",
    review = "r",
    example = "e",
    solved = "s",
    dismiss = "d",
    why = "w",
    ask = "a",
    ask_sidebar = "A",
  },
  check_on_startup = true,
  user_name = nil,
})
```

## Keymaps

Global keymaps exist only under `keymaps.prefix` (default `"<leader>p"`). Koan never maps bare keys globally.

- Change the prefix for all maps: `keymaps = { prefix = "<leader>k" }`
- Disable an individual map: `keymaps = { review = false }`
- Disable all global maps: `keymaps = false` (`keymaps = true` uses the defaults)
- Review notes in the quickfix list use Neovim's built-in `]q` and `[q` (`:cnext` / `:cprevious`); Koan does not remap them.

| Mode | Default | Config key | Action |
| --- | --- | --- | --- |
| `n` | `<leader>pp` | `toggle` | Toggle sidebar |
| `n` | `<leader>ph` | `pick` | Open help-type picker |
| `n` | `<leader>pn` | `next` | Next hint or step |
| `n` | `<leader>pb` | `back` | Previous hint or step |
| `n` | `<leader>pr` | `review` | Review current file |
| `n` | `<leader>pe` | `example` | Explain with a docs example |
| `n` | `<leader>ps` | `solved` | Mark Coach Review comment on cursor line as solved |
| `n` | `<leader>pd` | `dismiss` | Dismiss Coach Review comment on cursor line |
| `n` | `<leader>pw` | `why` | Open Coach Review explanation float on cursor line |
| `x` | `<leader>pa` | `ask` | Ask about visual selection in float |
| `x` | `<leader>pA` | `ask_sidebar` | Ask about visual selection in sidebar |

Single-letter shortcuts (`q`, `r`, `s`, `n`, `d`, `1`, `2`, `3`) and `<C-o>` in the ask float are buffer-local to Koan's sidebar and floats in normal mode only.

## Commands

`:Koan <subcommand>` supports:

`toggle`, `pick`, `ask`, `ask_sidebar`, `next`, `back`, `review`, `example`, `solved`, `dismiss`, `why`, `history`, `stop`, `retry`.

## Health check

Run `:checkhealth koan` to verify `curl`, `SUBQ_API_KEY`, Neovim version, keymap conflicts, and access to the configured model.

## How it stays code-free

Every request sends system instructions forbidding code or fixes for your file, and direct requests to write code are caught locally with:

> I won't write it for you. It sticks much better when the code is yours, and you're close.

Before any model reply is displayed, Koan checks it with SubQ Snap (`guard_model`). If Snap detects code meant for your file, Koan regenerates the answer up to `guard.max_regenerations` times and holds the reply back if it still contains code.

Because of this check, a reply shows up once it is complete and checked. While it arrives, the sidebar winbar shows a spinner with "thinking" or "streaming".

## Layout

- `lua/koan/init.lua` — setup, `:Koan` command, keymaps, autocmds, startup check, and status export.
- `lua/koan/config.lua` — default options and `setup()` merge.
- `lua/koan/highlights.lua` — highlight group definitions (`default = true`).
- `lua/koan/subq.lua` — HTTP adapter for SubQ chat, structured JSON, models, and Snap decisions.
- `lua/koan/sse.lua` — pure server-sent-events parser for streaming replies.
- `lua/koan/prompts.lua` — system prompt and cache-friendly message list builder.
- `lua/koan/guard.lua` — SubQ Snap no-code guardrail and regeneration loop.
- `lua/koan/decline.lua` — detects code-writing requests and formats the decline reply.
- `lua/koan/hints.lua` — hint level progression state (question, concept, where to look).
- `lua/koan/steps.lua` — getting-started step list state.
- `lua/koan/chat.lua` — thread state, streaming turns, guarded JSON calls, stop, and offline retry.
- `lua/koan/sidebar.lua` — right sidebar transcript and input windows, rendering, and spinner.
- `lua/koan/picker.lua` — help-type picker using `vim.ui.select`.
- `lua/koan/ask.lua` — highlight-to-ask floating window anchored to the selection.
- `lua/koan/history.lua` — persists and loads past threads in `stdpath("data")/koan/history.json`.
- `lua/koan/review.lua` — on-request file review rendered to the sidebar and quickfix list.
- `lua/koan/coach.lua` — on-save Coach Review ghost comments, stale tracking, dismiss, and re-check.
- `lua/koan/coach_float.lua` — floating explanation and re-check window for Coach Review comments.
- `lua/koan/quickfix.lua` — builds and sets quickfix lists.
- `lua/koan/status.lua` — short statusline string helper.
- `lua/koan/health.lua` — `:checkhealth koan` checks.

## Tests

```sh
nvim --headless -l tests/run.lua
```
