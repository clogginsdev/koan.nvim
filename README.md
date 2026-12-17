# koan.nvim

Koan is a coding coach for Neovim. Ask about a selection, work through a problem one hint at a time, or review a file without leaving the editor. Koan explains concepts and can show small examples using different names or data. It never edits your source files.

[First question](#ask-your-first-question) · [Reviews](#reviews) · [Providers](#providers) · [Keymaps](#keymaps) · [History](#history-and-local-data)

## Requirements

- Neovim 0.10+ (0.11+ recommended)
- `curl`
- An OpenAI-compatible chat-completions provider. By default, set `SUBQ_API_KEY` in the environment that launches Neovim. For a local model without a key, see [Ollama](#providers).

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

Run `:checkhealth koan` to check your setup. Use `:help koan` for an in-editor reference or add `require("koan").status()` to your statusline.

**Before you save:** Koan automatically reviews normal file buffers every second save by default, even with the sidebar closed. Requests can send the file path, source text, and conversation to your configured provider. Selecting lines focuses a question; it does **not** prevent surrounding code from being sent as context.

## Ask your first question

1. Select a few lines in Visual mode and press `<leader>pa`. For a specific range, try `:12,18Koan ask`.
2. Type a question like “Why does this loop skip the first item?” and press `<CR>`.
3. Press `n` in the popup for another hint or `<C-o>` to continue the same thread in the sidebar. Press `q` in Normal mode to close the popup.

For a new problem, use `:Koan pick`. **Getting started** breaks a goal into steps. **I'm stuck** starts with a question, then explains the concept, then points to where to look. **Review** checks the current file. For a regular chat, open the sidebar with `:Koan` or `<leader>pp`.

## Reviews

| | On demand | On save |
| --- | --- | --- |
| Start | `:Koan review` or `<leader>pr` | Every `review.every_nth_save` saves per buffer (default: 2) |
| Scope | Current file, within the context limit | First scan requests the file; later scans prioritize changed lines and revisit stale notes |
| Results | Sidebar notes, signs, and a quickfix list | Inline notes (default: 3 visible) and a quickfix list |

Open `:copen` to see the quickfix list. On a marked line, use `<leader>pw` to see why the coach flagged it. In the explanation window, press `n` for a hint, `s` to **re-check** your edit, or `d` to dismiss the note for this session. A changed line gets a hollow diamond until it is checked again.

Save reviews use a snapshot. Editing the file while a scan is running invalidates its results. When a batch of changed lines is too large for the generator or the guard, Koan carries unsent lines forward to later scans, accounting for insertions and deletions. A line that cannot fit on its own is skipped with a warning rather than blocking later reviews.

## Setup defaults

Pass only the options you want to change. For example, to put the sidebar on the left and review every save:

```lua
require("koan").setup({
  sidebar = { position = "left" },
  review = { every_nth_save = 1 },
})
```

<details>
<summary>All default options and trusted documentation sites</summary>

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

</details>

`max_context_tokens` defaults to `4,000,000` for models starting with `subq-savant` and `128,000` for other models. Koan estimates one token per four bytes of the JSON request, prioritizing instructions, your question and selected or changed lines over background code and older turns. The guard has its own `guard.max_context_tokens` limit (by default the smaller of the generation limit and `128,000`). If the full reply and necessary source cannot fit, Koan holds the reply back.

## Providers

Choose one setup below. Chat uses streaming `/chat/completions`; reviews and Getting started request structured JSON with `response_format.json_schema`. Check that your model supports these features.

`provider.api_key_env` names an environment variable, not the key itself. Omitting it inherits `SUBQ_API_KEY`, even if you change providers. Set it explicitly for each provider, or use `""` to send no `Authorization` header.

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
- Use `:cnext` / `:cprevious` or Neovim's `]q` / `[q` where available. Koan does not remap them.

| Mode | Default | Config key | Action |
| --- | --- | --- | --- |
| `n` | `<leader>pp` | `toggle` | Toggle sidebar |
| `n` | `<leader>ph` | `pick` | Open help-type picker |
| `n` | `<leader>pn` | `next` | Next hint or step |
| `n` | `<leader>pb` | `back` | Previous hint or step |
| `n` | `<leader>pr` | `review` | Review current file |
| `n` | `<leader>pe` | `example` | Explain with a docs example |
| `n` | `<leader>ps` | `solved` | Re-check the note on this line; remove it if solved |
| `n` | `<leader>pd` | `dismiss` | Dismiss Coach Review comment on cursor line |
| `n` | `<leader>pw` | `why` | Open Coach Review explanation float on cursor line |
| `x` | `<leader>pa` | `ask` | Ask about visual selection in float |
| `x` | `<leader>pA` | `ask_sidebar` | Ask about visual selection in sidebar |

### Inside Koan

The sidebar opens in Insert mode. Press `<CR>` to send or `<C-j>` for a newline. From your code, `<leader>pp` refocuses an open sidebar; from the sidebar it closes both panes and returns you to your code.

These shortcuts are local to Koan in Normal mode:

| Where | Keys |
| --- | --- |
| Either sidebar pane | `q` close, `<C-c>` stop; in an empty thread, `1` Getting started, `2` I'm stuck, `3` Review |
| Transcript | `i` / `a` focus input, `<CR>` jump to a referenced line, `r` retry |
| Ask popup | `n` next hint, `r` retry, `<C-c>` stop, `<C-o>` move to sidebar, `q` / `<Esc>` close |
| Long popup replies | `j` / `k`, arrow keys, `<C-u>` / `<C-d>`, Page Up / Down, or mouse wheel |

You can draft a follow-up while a reply is loading. Background replies do not switch the active sidebar thread or erase its draft. Selecting a different thread clears the sidebar input.

## Commands

Run `:Koan` with no arguments to toggle the sidebar. Each config key in the [keymaps table](#keymaps) is also a subcommand, such as `:Koan example` or `:Koan ask_sidebar`. Three more commands have no default global mapping:

- `:Koan history` picks a saved conversation.
- `:Koan stop` cancels the active request and its scheduled retry. If you stop before the first answer, `:Koan next` still uses your question.
- `:Koan retry` retries the last request. Offline chats retry automatically after `retry_seconds` (default: 20 seconds).

When an Ask popup is open, `next`, `back`, `stop`, and `retry` target that popup before the sidebar.

## History and local data

Koan saves up to 100 threads in `stdpath("data")/koan/history.json`. The file contains paths and conversation text. New selection records store line numbers and a digest rather than a separate copy of the selected lines. Koan merges saves from concurrent editors under a lock. If the JSON is corrupt, Koan backs it up beside the history file with a `.corrupt` suffix and reports the backup path.

A live thread follows a buffer renamed with `:file` on the next send. Restored threads stay tied to the original path. If the file is unavailable or the selection no longer matches, history opens read-only. Reopen the original file and pick the thread again, or start a new question with a fresh selection.

## Official docs links

`search.timeout_seconds` defaults to 4 seconds total for a reply's link checks, including retries and optional Exa search. When time runs out, Koan shows the checked reply without unresolved links.

Koan only shows a documentation link after it matches the filetype's `search.trusted` allowlist (domain plus optional path prefix, no scheme) and responds with a live 2xx or 3xx `HEAD`/`GET` check. Unverified, untrusted, or dead URLs are cleared from coach notes and stripped from chat replies.

Exa search is optional. With `EXA_API_KEY` set, Koan can send a search topic to Exa for a missing or failed link in a docs example or coach note. It restricts results to trusted sites and checks the returned URL. Without a key, Koan skips Exa but can still contact trusted sites to verify links, even with a local model. Koan caches lookups by topic and filetype in `stdpath("cache")/koan/docs.json`.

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

The automatic provider check runs on first command use, not when Neovim starts. Set `check_on_startup = false` to skip that check. This does not disable on-save reviews.

## How the guard works

Every request sends system instructions forbidding code or fixes that belong in your file; short illustrative examples on different names or data are allowed. Direct requests to write the code for your file are caught locally with:

> I won't write it for you. It sticks much better when the code is yours, and you're close.

By default, Koan checks complete replies before displaying them. It compares code-like replies against a local source index, then checks replies that pass locally with SubQ Snap (`guard_model`) on SubQ or a yes/no call to the same model on other providers. This extra call includes the reply and file context. If a reply looks like a solution for your file, Koan tries up to `guard.max_regenerations` more times (default: 2). A failed check does not display the unchecked answer.

While you wait, the sidebar winbar shows a spinner. The transcript and Ask popup show a rotating braille cube with the current request status.

## Layout

- `lua/koan/init.lua` — setup, `:Koan` command, keymaps, autocmds, startup check, and status export.
- `lua/koan/config.lua` — default options, provider helpers, and `setup()` merge.
- `lua/koan/highlights.lua` — highlight group definitions (`default = true`).
- `lua/koan/provider.lua` — HTTP adapter for OpenAI-compatible chat completions, structured JSON, models, and SubQ Snap decisions.
- `lua/koan/search.lua` — trusted docs allowlist, HEAD/GET link verification, optional Exa search, and cache.
- `lua/koan/sse.lua` — pure server-sent-events parser for streaming replies.
- `lua/koan/loader.lua` — braille spinner and rotating braille-dot cube frames, colors, and status text for in-progress replies.
- `lua/koan/layout.lua` — shared text wrapping, truncation, and popup placement.
- `lua/koan/request.lua` — cancellation, job tracking, and delayed retries.
- `lua/koan/transcript.lua` — transcript formatting and highlights.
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

Run from the repository root. The suite uses stubbed providers and does not require API keys.

```sh
nvim --headless -l tests/run.lua
```
