local commands = require('pb.commands')
local config = require('pb.config')
local core = require('pb.core')
local testing = require('pb.testing')

---@type vim.lsp.Config
return {
  cmd = function(dispatchers, client_cfg)
    local cfg = config.get()
    local root = (client_cfg and client_cfg.root_dir) or vim.fn.getcwd()
    local st = root and vim.uv.fs_stat(root) or nil
    if not st or st.type ~= 'directory' then
      root = vim.fn.getcwd()
    end
    local argv = core.build_lsp_cmd(cfg.path, cfg.include_paths, cfg.config_path, root)
    return vim.lsp.rpc.start(argv, dispatchers, {
      cwd = root,
    })
  end,
  filetypes = { 'proto', 'yaml.pb', 'yaml.pb_rules' },
  workspace_required = false,
  root_dir = function(bufnr, on_dir)
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(bufnr) or not vim.lsp.is_enabled('pb') then
        return
      end
      local cfg = config.get()
      local exe = (cfg.path ~= nil and cfg.path ~= '') and cfg.path or 'pb'
      if vim.fn.executable(exe) ~= 1 then
        return
      end
      on_dir(core.resolve_buffer_root(bufnr))
    end)
  end,
  commands = {
    ['pb.dep.tidy'] = function(cmd, ctx)
      local args = type(cmd.arguments) == 'table' and cmd.arguments or {}
      commands.run_dep_verb('tidy', args[1], nil, ctx and ctx.bufnr)
    end,
    ['pb.dep.download'] = function(cmd, ctx)
      local args = type(cmd.arguments) == 'table' and cmd.arguments or {}
      commands.run_dep_verb('download', args[1], nil, ctx and ctx.bufnr)
    end,
    ['pb.test'] = function(cmd, ctx)
      local client = vim.lsp.get_client_by_id(ctx.client_id)
      if client then
        testing.execute_on_client(client, 'pb.test', cmd.arguments or {}, ctx.bufnr or 0)
      end
    end,
    ['pb.test.rule'] = function(cmd, ctx)
      local client = vim.lsp.get_client_by_id(ctx.client_id)
      if client then
        testing.execute_on_client(client, 'pb.test.rule', cmd.arguments or {}, ctx.bufnr or 0)
      end
    end,
  },
}
