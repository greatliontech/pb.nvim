local config = require('pb.config')

local M = {}

function M.check()
  vim.health.start('pb.nvim')

  if vim.fn.has('nvim-0.11') == 1 then
    vim.health.ok(string.format('Neovim %s (>= 0.11)', tostring(vim.version())))
  else
    vim.health.error('pb.nvim requires Neovim >= 0.11 for native vim.lsp.config / lsp/pb.lua support')
  end

  local cfg = config.get()
  local exe = vim.fn.exepath(cfg.path)
  if exe ~= '' then
    local res = vim.system({ exe, 'version' }, { text = true }):wait()
    if res.code == 0 then
      vim.health.ok(string.format('Found %s (%s)', exe, vim.trim(res.stdout or '')))
    else
      vim.health.warn(string.format('Found %s, but `pb version` exited with %d', exe, res.code))
    end
  else
    vim.health.error(string.format('Executable %q not found on PATH', cfg.path), {
      'Install `pb` on PATH or configure `require("pb").setup({ path = "/path/to/pb" })`.',
    })
  end

  local clients = vim.lsp.get_clients({ name = 'pb' })
  if #clients > 0 then
    vim.health.ok(string.format('%d active `pb` LSP client(s)', #clients))
  else
    vim.health.info('No `pb` LSP client currently attached (opens automatically on .proto / pb.yaml / *.rules.yaml)')
  end

  for _, lang in ipairs({ 'proto', 'yaml', 'cel' }) do
    local ok = pcall(vim.treesitter.language.inspect, lang)
    if ok then
      vim.health.ok(string.format('Tree-sitter parser `%s` is installed', lang))
    else
      vim.health.info(string.format('Optional Tree-sitter parser `%s` is not installed (`pb lsp` semantic tokens still work)', lang))
    end
  end
end

return M
