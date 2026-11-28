local config = require('pb.config')
local core = require('pb.core')

local M = {}

---@param bufnr integer
---@return vim.lsp.Client|nil
function M.find_pb_client(bufnr)
  local clients = vim.lsp.get_clients({ bufnr = bufnr, name = 'pb' })
  if #clients > 0 then
    return clients[1]
  end
  local all = vim.lsp.get_clients({ name = 'pb' })
  return all[1]
end

---@param command string
---@param args string[]
---@param res table
---@param fallback_file string
local function report_test_result(command, args, res, fallback_file)
  local norm = core.normalize_test_result(res)
  local cfg = config.get()
  local root = fallback_file ~= '' and (core.discover_project_root(fallback_file) or vim.fs.dirname(fallback_file)) or vim.fn.getcwd()
  local exp_incs = {}
  for _, inc in ipairs(cfg.include_paths or {}) do
    local e = core.expand_workspace_var(inc, root)
    if e ~= '' then
      table.insert(exp_incs, e)
    end
  end
  local exp_cfg = core.expand_workspace_var(cfg.config_path or '', root)

  local qf_items = {}
  for _, c in ipairs(norm.cases) do
    if not c.passed then
      local fname = core.resolve_suite_file_path(c.suite_file, fallback_file, exp_incs, exp_cfg)
      if #c.failures == 0 then
        table.insert(qf_items, {
          filename = fname,
          lnum = 1,
          col = 1,
          type = 'E',
          text = string.format('%s: failed', c.case_name),
        })
      else
        for _, f in ipairs(c.failures) do
          table.insert(qf_items, {
            filename = fname,
            lnum = 1,
            col = 1,
            type = 'E',
            text = string.format('%s: %s', c.case_name, f),
          })
        end
      end
    end
  end

  vim.fn.setqflist({}, ' ', {
    title = string.format('%s (%s)', command, table.concat(args, ' ')),
    items = qf_items,
  })

  local scope = args[2] or vim.fn.fnamemodify(fallback_file, ':t')
  if norm.failed == 0 then
    vim.notify(string.format('pb test (%s): %d passed', scope, norm.passed), vim.log.levels.INFO)
  else
    vim.notify(
      string.format('pb test (%s): %d failed, %d passed (see :copen)', scope, norm.failed, norm.passed),
      vim.log.levels.WARN
    )
    vim.cmd('botright copen')
  end
end

---@param client vim.lsp.Client
---@param command string
---@param args any[]
---@param bufnr integer
---@param on_done? fun(err: any, norm: table|nil)
function M.execute_on_client(client, command, args, bufnr, on_done)
  local fallback_file = vim.api.nvim_buf_get_name(bufnr)
  client:request('workspace/executeCommand', {
    command = command,
    arguments = args,
  }, function(err, result)
    if err then
      local msg = err.message or vim.inspect(err)
      vim.notify(string.format('pb test failed: %s', msg), vim.log.levels.ERROR)
      if on_done then
        on_done(err, nil)
      end
      return
    end
    report_test_result(command, args, result, fallback_file)
    if on_done then
      on_done(nil, core.normalize_test_result(result))
    end
  end, bufnr)
end

---@param rule_id? string
---@param bufnr? integer
---@param on_done? fun(err: any, norm: table|nil)
function M.run_buffer_tests(rule_id, bufnr, on_done)
  local buf = bufnr or vim.api.nvim_get_current_buf()
  local fname = vim.api.nvim_buf_get_name(buf)
  if not core.is_rule_suite_file(fname) then
    vim.notify('Current buffer is not a *.rules.yaml, *_test.proto, or *.test.yaml file.', vim.log.levels.WARN)
    return
  end
  local client = M.find_pb_client(buf)
  if not client then
    vim.notify('pb language server is not attached.', vim.log.levels.ERROR)
    return
  end
  local uri = vim.uri_from_bufnr(buf)
  local command = (rule_id and rule_id ~= '') and 'pb.test.rule' or 'pb.test'
  local args = (rule_id and rule_id ~= '') and { uri, rule_id } or { uri }
  M.execute_on_client(client, command, args, buf, on_done)
end

return M
