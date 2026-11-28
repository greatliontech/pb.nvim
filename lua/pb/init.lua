local bootstrap = require('pb.bootstrap')
local commands = require('pb.commands')
local config = require('pb.config')

local M = {}

local function cli_signature(cfg)
  return vim.inspect({
    path = cfg.path,
    include_paths = cfg.include_paths,
    config_path = cfg.config_path,
  })
end

---@param opts? table
function M.setup(opts)
  bootstrap.bootstrap()
  local prev_sig = cli_signature(config.get())
  local cfg = config.set(opts)
  local next_sig = cli_signature(cfg)

  if vim.fn.has('nvim-0.11') ~= 1 then
    return
  end

  if not cfg.auto_enable or vim.g.pb_no_auto_enable then
    commands.stop_pb_lsp()
    vim.schedule(function()
      if not vim.lsp.is_enabled('pb') then
        commands.stop_pb_lsp()
      end
    end)
    return
  end

  local existing = vim.lsp.get_clients({ name = 'pb', _uninitialized = true })
  if prev_sig ~= next_sig and (#existing > 0 or vim.lsp.is_enabled('pb')) then
    commands.stop_pb_lsp()
  end
  vim.lsp.enable('pb', true)
end

return M
