# koan.nvim

Koan is a Neovim coding coach that helps you think through your code without writing it for you. It asks guiding questions, gives staged hints, reviews your files on request or on save, and quotes official documentation, while never editing your buffers or supplying fixes for your file.

## Requirements

- Neovim 0.10+ (0.11+ recommended)
- `curl`
- An OpenAI-compatible chat-completions provider (defaults to SubQ Savant with `SUBQ_API_KEY`; local providers like Ollama need no key)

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
  provider = {
    base_url = "https://api.subq.ai/v1",
    model = "subq-savant-1.4",
    api_key_env = "SUBQ_API_KEY",
    max_tokens = 4096,
  },
  model_name = "SubQ Savant",
  guard_model = "subq-snap-1.2",
  max_context_tokens = nil,
  reasoning_effort = nil,
  timeout_seconds = 30,
  retry_seconds = 20,
  guard = { enabled = true, threshold = 0.5, max_regenerations = 2 },
  review = { every_nth_save = 2, max_visible = 3 },
  search = {
    timeout_seconds = 4,
    provider = "exa",
    api_key_env = "EXA_API_KEY",
    trusted = {
      lua = {
        "www.lua.org/manual/5.4",
        "www.lua.org/manual/5.5",
        "lua.org/manual/5.4",
        "lua.org/manual/5.5",
      },
      vim = { "neovim.io/doc", "www.lua.org/manual" },
      javascript = { "developer.mozilla.org" },
      javascriptreact = { "developer.mozilla.org", "react.dev/reference" },
      typescript = { "developer.mozilla.org", "www.typescriptlang.org/docs" },
      typescriptreact = { "developer.mozilla.org", "www.typescriptlang.org/docs", "react.dev/reference" },
      python = { "docs.python.org" },
      html = { "developer.mozilla.org" },
      css = { "developer.mozilla.org" },
      rust = { "doc.rust-lang.org" },
      go = { "pkg.go.dev", "go.dev/doc" },
      c = { "en.cppreference.com/w/c" },
      cpp = { "en.cppreference.com/w/cpp" },
      ruby = { "docs.ruby-lang.org" },
      sh = { "www.gnu.org/software/bash/manual" },
      bash = { "www.gnu.org/software/bash/manual" },
    },
  },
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

`max_context_tokens` defaults to `4,000,000` for models starting with `subq-savant` and `128,000` for other models. Koan estimates one token per four bytes of the JSON request, prioritizing instructions, your question and selected or changed lines over background code and older turns. The guard has its own `guard.max_context_tokens` limit (by default the smaller of the generation limit and `128,000`). If the full reply and necessary source cannot fit, Koan holds the reply back.

## Providers

Koan works with any OpenAI-compatible `/chat/completions` endpoint. If `api_key_env` is unset or empty, no `Authorization` header is sent.

SubQ (default):

```lua
require("koan").setup({
  provider = {
    base_url = "https://api.subq.ai/v1",
    model = "subq-savant-1.4",
    api_key_env = "SUBQ_API_KEY",
  },
  model_name = "SubQ Savant",
})
```

OpenAI:

```lua
require("koan").setup({
  provider = {
    base_url = "https://api.openai.com/v1",
    model = "gpt-4o-mini",
    api_key_env = "OPENAI_API_KEY",
  },
  model_name = "GPT-4o mini",
})
```

OpenRouter:

```lua
require("koan").setup({
  provider = {
    base_url = "https://openrouter.ai/api/v1",
    model = "openai/gpt-4o-mini",
    api_key_env = "OPENROUTER_API_KEY",
  },
  model_name = "OpenRouter",
})
```

Ollama (local, no API key):

```lua
require("koan").setup({
  provider = {
    base_url = "http://127.0.0.1:11434/v1",
    model = "qwen2.5-coder:7b",
    api_key_env = "",
  },
  model_name = "Ollama",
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

Sidebar shortcuts (`q`, `r`, `1`, `2`, `3`, and `i`/`a` in the transcript) and `<C-o>` in the ask float are buffer-local and work in normal mode only. Long ask-float replies scroll with `j`/`k`, `<Up>`/`<Down>`, `<C-u>`/`<C-d>`, `<PageUp>`/`<PageDown>`, or the mouse wheel.

The sidebar opens focused on its input pane. Press `<CR>` to send (in normal or insert mode) and `<C-j>` for a newline; press `i` in the transcript to jump back to the input. `<leader>pp` or `q` closes the sidebar when it is focused, and `<leader>pp` from your code refocuses the input. In the empty transcript, `1`, `2`, and `3` start Getting started, I'm stuck, or Review. Closing either sidebar pane closes the whole sidebar and returns focus to your code window.

## Commands

`:Koan <subcommand>` supports:

`toggle`, `pick`, `ask`, `ask_sidebar`, `next`, `back`, `review`, `example`, `solved`, `dismiss`, `why`, `history`, `stop`, `retry`.

History reopens the original file, not the current buffer. If the file is unavailable or a saved selection cannot be verified, the transcript is read-only. Reopen the file and pick the thread again, or start a new question with a fresh selection.

## Official docs links

`search.timeout_seconds` defaults to 4 seconds total for a reply's link checks, including retries and optional Exa search. When time runs out, Koan shows the checked reply without unresolved links.

Koan only shows a documentation link after it matches the filetype's `search.trusted` allowlist (domain plus optional path prefix, no scheme) and responds with a live 2xx or 3xx `HEAD`/`GET` check. Unverified, untrusted, or dead URLs are cleared from coach notes and stripped from chat replies.

Exa search (`search.provider = "exa"`, `search.api_key_env = "EXA_API_KEY"`) is optional. When the key is set, Koan falls back to Exa restricted to `search.trusted` when a model URL is missing, untrusted, or dead, and verifies the hit before showing it. Without a key, Exa search is skipped silently and trusted live URLs from the model can still be used. Verified results are cached under `stdpath("cache")/koan`.

Add filetypes in `setup()` without replacing the built-in entries:

```lua
require("koan").setup({
  search = {
    trusted = {
      zig = { "ziglang.org/documentation" },
    },
  },
})
```

## Health check

Run `:checkhealth koan` to verify `curl`, API key configuration (warned if missing, since local providers do not need one), docs search status, Neovim version, keymap conflicts, and `GET {base_url}/models` for the configured model (warned if unlisted or unsupported).

## How it stays code-free

Every request sends system instructions forbidding code or fixes that belong in your file; short illustrative examples on different names or data are allowed. Direct requests to write the code for your file are caught locally with:

> I won't write it for you. It sticks much better when the code is yours, and you're close.

Before any model reply is displayed, Koan runs a code guard. On SubQ (`api.subq.ai`), it uses SubQ Snap (`guard_model`); on all other providers, it makes a short yes/no check with the same configured model. The guard allows general example code and documentation quotes, but blocks exact code, fixes, or solutions for your file. If it detects code meant for your file, Koan regenerates the answer up to `guard.max_regenerations` times and holds the reply back if it still contains code (or if the non-SubQ guard call fails or cannot be parsed).

Because of this check, a reply shows up once it is complete and checked. While it arrives, the sidebar winbar, transcript, and ask popup show an animated square green braille-dot cube with `thinking...` or `streaming...`.

## Layout

- `lua/koan/init.lua` — setup, `:Koan` command, keymaps, autocmds, startup check, and status export.
- `lua/koan/config.lua` — default options, provider helpers, and `setup()` merge.
- `lua/koan/highlights.lua` — highlight group definitions (`default = true`).
- `lua/koan/provider.lua` — HTTP adapter for OpenAI-compatible chat completions, structured JSON, models, and SubQ Snap decisions.
- `lua/koan/search.lua` — trusted docs allowlist, HEAD/GET link verification, optional Exa search, and cache.
- `lua/koan/sse.lua` — pure server-sent-events parser for streaming replies.
- `lua/koan/loader.lua` — braille spinner and rotating braille-dot cube frames, colors, and status text for in-progress replies.
- `lua/koan/prompts.lua` — system prompt, context trimming, and cache-friendly message list builder.
- `lua/koan/guard.lua` — no-code guardrail (SubQ Snap or yes/no model check) and regeneration loop.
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
