# pb.nvim — Neovim Plugin Specification

`pb.nvim` is the thin Neovim (`>= 0.11`) client for `pb` (`pb lsp` and explicit `pb` CLI commands), supporting native Neovim packages (`packpath` and Neovim `0.12+` `vim.pack.add`) and `lazy.nvim` with zero external Lua plugin dependencies.

## Ownership and non-mutation invariants

- **Zero semantic duplication:** `pb.nvim` delegates all Protocol Buffers, `pb.yaml`/`pb.work`/`pb.lock`, CEL rule analysis, diagnostics, hover, document highlights, selection ranges, completion (including auto-imports, custom option and textformat aggregate completions, and dynamic YAML completions), symbols, semantic tokens, navigation, refactoring, code actions, and canonical formatting (`vim.lsp.buf.format`) to `pb lsp` over stdio JSON-RPC 2.0 (negotiating `utf-8` position encoding natively).
- **No silent lockfile or disk mutation:** Editor sessions never invoke `pb dep tidy`, `pb dep download`, or `pb generate` automatically. Explicit mutating commands (`:Pb tidy`, `:Pb download`, `:Pb generate`, and `pb.dep.tidy` / `pb.dep.download` CodeActions) refuse with an error if `pb.lock` in the target project root has unsaved `:modified` buffer changes, and prompt to save modified governed `pb.yaml` or `pb.work` buffers (including `pb.work` `use` members and explicit `--config` files) before running the CLI on disk.
- **Read-only external sources:** Materialized external module files (`**/@v/*.dir/**`) and materialized Well-Known Types (`**/wkt/<24-hex>/**`) opened in Neovim are marked `nomodifiable` and `readonly` automatically.

## Filetypes and Tree-sitter queries

- Registered idempotently by both `ftdetect/pb.lua` (so `lazy.nvim` filetype-triggered loading detects `yaml.pb` and `yaml.pb_rules` before `plugin/pb.lua` executes) and `lua/pb/bootstrap.lua` (invoked by `plugin/pb.lua` and `require('pb').setup()`).
- `*.proto` -> Neovim's built-in `proto` filetype; `queries/proto/highlights.scm` (`;; extends`) highlights `// pb:ignore <RULE>` directive comments when the `proto` Tree-sitter parser is installed.
- `pb.yaml`, `pb.work`, `pb.lock` -> compound filetype `yaml.pb` (mapped to the `yaml` Tree-sitter language via `vim.treesitter.language.register('yaml', ...)` while preventing generic `yamlls` from attaching).
- `<stem>.rules.yaml`, `<stem>.test.yaml` (requiring a non-empty `<stem>`) -> compound filetype `yaml.pb_rules` (mapped to the `yaml` Tree-sitter language; `queries/yaml/injections.scm` injects `cel` into `cel:` and `replacement_cel:` plain, quoted, flow-mapping, and block-scalar expressions when the `cel` Tree-sitter parser is installed).

## Native LSP integration (`lsp/pb.lua`)

- Discovered natively by Neovim `0.11+` on `'runtimepath'` via `vim.lsp.config('pb', ...)` and enabled automatically by `plugin/pb.lua` unless `vim.g.pb_no_auto_enable` or `setup({ auto_enable = false })` is set.
- Dynamically computes `cmd` (`{ <path>, 'lsp', ['-I', <dir>...], ['--config', <file>] }`) from `require('pb.config')`.
- Resolves `root_dir` per `REQ-cfg-discovery`: enclosing `pb.work` (when the buffer lies at the workspace root or inside a declared `use` member without an unlisted intermediate `pb.yaml`, and `.` is in `use` if `pb.work` coexists with `pb.yaml`), else nearest `pb.yaml`, else `.git` or the buffer's directory (`workspace_required = false`).
- Handles client-side LSP commands on `vim.lsp.Config.commands`:
  - `pb.dep.tidy` and `pb.dep.download` (from `pb lsp`'s `unpinned` Quick Fix CodeActions, accepting `arguments[1]` as `projectRoot`), enforcing clean `pb.lock` / governed manifest state, running `pb dep tidy` or `pb dep download` asynchronously via `vim.system`, and sending `workspace/didChangeWatchedFiles` so `unpinned` diagnostics clear immediately.
  - `pb.test` and `pb.test.rule` (from `pb lsp` CodeLens), executing `workspace/executeCommand` over live unsaved buffers and reporting results via `vim.notify` and the quickfix list.

## User commands and healthcheck

- **`:Pb <subcommand>`** (with tab completion):
  - `:Pb check` — runs `pb check` asynchronously and populates the quickfix list.
  - `:Pb breaking [<against>]` — runs `pb breaking` (`--against <against>` or configured `breaking_baseline`), resolving `.proto` import paths across `root:` subdirectories, `pb.work` `use` members, and `-I` include roots into the quickfix list.
  - `:Pb generate` — runs `pb generate` asynchronously after verifying clean `pb.lock` and governed manifests.
  - `:Pb tidy` / `:Pb download` — runs `pb dep tidy` / `pb dep download` asynchronously after verifying clean `pb.lock` and governed manifests, then refreshes `pb lsp` watched files.
  - `:Pb test [<rule_id>]` — runs `pb.test` (or `pb.test.rule` when `<rule_id>` is supplied) on the current rule/fixture buffer via `pb lsp` over live unsaved buffer contents.
  - `:Pb restart` — stops and restarts active `pb` LSP clients.
- **`:checkhealth pb`** (`lua/pb/health.lua`): validates Neovim `>= 0.11`, checks the configured `pb` executable and `pb version`, reports active `pb` LSP clients, and checks optional `proto`, `yaml`, and `cel` Tree-sitter parsers.
