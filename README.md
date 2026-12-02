# pb.nvim

Protocol Buffers (`proto2`, `proto3`, Editions), `pb.yaml` / `pb.work` / `pb.lock`, and CEL rule-authoring (`*.rules.yaml`, `*.test.yaml`) support for Neovim `0.11+`, powered natively by `pb lsp`.

Zero plugin dependencies — built exclusively for **native Neovim packages** (`packpath` / Neovim `0.12+` `vim.pack.add`) and **`lazy.nvim`**.

## Features

- **Native Neovim `0.11+` LSP (`pb lsp`, UTF-8 encoding):** Live diagnostics, Go to Definition (including into cached dependencies and read-only `google/protobuf/*.proto` Well-Known Types), Find References, Document Highlights, Selection Ranges, Hover, Completion (auto-imports, descriptor-driven custom options & textformat aggregates, and dynamic `pb.yaml` / `*.rules.yaml` completions), Document & Workspace Symbols, Semantic Tokens, Safe Cross-File Rename, Canonical Formatting (`pb fmt`), and Quick Fixes (`fix` edits, `// pb:ignore`, missing-import insertion, unused-import removal, next field tag, and `pb dep tidy` / `pb dep download`).
- **Filetypes & Tree-sitter Queries:** Compound filetypes (`yaml.pb`, `yaml.pb_rules`) isolating `pb` YAML files from generic YAML servers, `// pb:ignore` directive highlights for `proto`, and embedded `cel` Tree-sitter injections inside `cel:` and `replacement_cel:` expressions.

## Requirements

- Neovim `>= 0.11.0` (`0.12+` recommended)
- `pb` on `PATH` (or configured via `path` in `require('pb').setup(...)`)

## Installation

### `lazy.nvim`

```lua
{
  "greatliontech/pb.nvim",
  opts = {},
}
```

### Native Neovim `0.12+` (`vim.pack.add`)

```lua
vim.pack.add({ "https://github.com/greatliontech/pb.nvim" })
```

### Native `packpath` (`0.11+`)

Clone into `~/.local/share/nvim/site/pack/plugins/start/pb.nvim`. No `setup()` call is required unless overriding defaults.

## Configuration (Optional)

```lua
require("pb").setup({
  path = "pb",              -- Path or command name of the pb executable
  include_paths = {},       -- Extra -I include directories for manifest-free .proto roots
  config_path = "",         -- Optional explicit --config pb.yaml path
  breaking_baseline = "",   -- Optional default --against ref/path for :Pb breaking
  auto_enable = true,       -- Call vim.lsp.enable("pb") automatically
})
```

## Commands & Health

- `:Pb check` — run `pb check` and populate the quickfix list
- `:Pb breaking [against]` — run `pb breaking` against a baseline ref/path and populate quickfix
- `:Pb generate` — run `pb generate` (guards against unsaved `pb.lock` edits)
- `:Pb tidy` / `:Pb download` — run `pb dep tidy` / `pb dep download` and refresh `pb lsp`
- `:Pb test [RULE_ID]` — run declarative rule tests over live unsaved buffers via `pb lsp`
- `:Pb restart` — restart `pb lsp`
- `:checkhealth pb` — inspect `pb` binary, LSP status, and optional `proto`/`yaml`/`cel` Tree-sitter parsers

## Verification

```sh
task check
```
