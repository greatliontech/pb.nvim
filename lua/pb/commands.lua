local config = require('pb.config')
local core = require('pb.core')
local testing = require('pb.testing')

local M = {}

local function list_modified_file_buffers()
  local dirty = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].modified and vim.bo[b].buftype == '' then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= '' then
        table.insert(dirty, { bufnr = b, path = name })
      end
    end
  end
  return dirty
end

local function collect_open_pb_work_texts(target_root)
  local want_key = core.normalize_fs_key(target_root .. '/pb.work')
  local texts = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == '' then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= '' and core.normalize_fs_key(name) == want_key then
        local lines = vim.api.nvim_buf_get_lines(b, 0, -1, false)
        table.insert(texts, table.concat(lines, '\n'))
      end
    end
  end
  return texts
end

---@param explicit_root? string
---@param bufnr? integer
---@return string
function M.resolve_target_root(explicit_root, bufnr)
  return core.resolve_buffer_root(bufnr, explicit_root, { fallback_cwd_for_cache = true })
end

---@param target_root string
---@param op_label string
---@param explicit_config_path? string
---@return boolean
function M.ensure_clean_manifest_and_lock(target_root, op_label, explicit_config_path)
  local dirty = list_modified_file_buffers()
  local dirty_paths = {}
  for _, d in ipairs(dirty) do
    table.insert(dirty_paths, d.path)
  end

  local lock_conflict = core.find_dirty_lock_conflict(target_root, dirty_paths)
  if lock_conflict then
    vim.notify(
      string.format('Cannot run "%s": %s has unsaved buffer changes. Save or revert pb.lock first.', op_label, lock_conflict),
      vim.log.levels.ERROR
    )
    return false
  end

  local extra_work_texts = collect_open_pb_work_texts(target_root)
  local governed_keys = {}
  for _, gp in ipairs(core.collect_governed_manifests(target_root, explicit_config_path, extra_work_texts)) do
    governed_keys[core.normalize_fs_key(gp)] = true
  end

  local dirty_manifests = {}
  for _, d in ipairs(dirty) do
    if governed_keys[core.normalize_fs_key(d.path)] then
      table.insert(dirty_manifests, d)
    end
  end

  if #dirty_manifests > 0 then
    -- In non-interactive headless sessions (`nvim --headless`), refuse rather than blocking on confirm().
    if #vim.api.nvim_list_uis() == 0 then
      vim.notify(
        string.format('Cannot run "%s": unsaved changes in %s.', op_label, dirty_manifests[1].path),
        vim.log.levels.ERROR
      )
      return false
    end
    local choice = vim.fn.confirm(
      string.format('Save modified manifest(s) before running "%s"?', op_label),
      '&Save and Run\n&Cancel',
      2
    )
    if choice ~= 1 then
      return false
    end
    for _, d in ipairs(dirty_manifests) do
      vim.api.nvim_buf_call(d.bufnr, function()
        vim.cmd('silent write')
      end)
      if vim.bo[d.bufnr].modified then
        return false
      end
    end
  end
  return true
end

---@param target_root string
---@param explicit_config_path? string
function M.notify_lsp_watched_files(target_root, explicit_config_path)
  -- Reload any unmodified open buffers from disk first so openDocs overlays do not shadow disk.
  vim.cmd('silent! checktime')

  local paths = { target_root .. '/pb.lock' }
  for _, p in ipairs(core.collect_governed_manifests(target_root, explicit_config_path)) do
    table.insert(paths, p)
  end

  local changes = {}
  for _, p in ipairs(paths) do
    local change_type = vim.uv.fs_stat(p) ~= nil and 2 or 3
    table.insert(changes, { uri = vim.uri_from_fname(p), type = change_type })
  end

  for _, client in ipairs(vim.lsp.get_clients({ name = 'pb' })) do
    client:notify('workspace/didChangeWatchedFiles', { changes = changes })
  end
end

local function run_async(cmd, cwd, on_exit)
  local exe = (cmd[1] ~= nil and cmd[1] ~= '') and cmd[1] or 'pb'
  if vim.fn.executable(exe) ~= 1 then
    vim.schedule(function()
      vim.notify(string.format('pb executable %q not found on PATH.', exe), vim.log.levels.ERROR)
      on_exit({ code = 127, stdout = '', stderr = '', already_notified = true })
    end)
    return
  end
  cmd[1] = exe
  vim.system(cmd, { cwd = cwd, text = true }, function(res)
    vim.schedule(function()
      on_exit(res)
    end)
  end)
end

local function expanded_context_for_root(cfg, root)
  local exp_incs = {}
  for _, inc in ipairs(cfg.include_paths or {}) do
    local e = core.expand_workspace_var(inc, root)
    if e ~= '' then
      table.insert(exp_incs, e)
    end
  end
  local exp_cfg = core.expand_workspace_var(cfg.config_path or '', root)
  return exp_incs, exp_cfg
end

---@param subverb 'tidy'|'download'
---@param explicit_root? string
---@param on_done? fun(code: integer)
---@param bufnr? integer
function M.run_dep_verb(subverb, explicit_root, on_done, bufnr)
  local root = M.resolve_target_root(explicit_root, bufnr)
  local cfg = config.get()
  local _, exp_cfg = expanded_context_for_root(cfg, root)
  local label = 'pb dep ' .. subverb
  if not M.ensure_clean_manifest_and_lock(root, label, exp_cfg) then
    if on_done then
      on_done(1)
    end
    return
  end

  local cmd = { cfg.path, 'dep', subverb }
  run_async(cmd, root, function(res)
    if not res.already_notified then
      M.notify_lsp_watched_files(root, exp_cfg)
      if res.code == 0 then
        vim.notify(label .. ' completed.', vim.log.levels.INFO)
      else
        local detail = vim.trim((res.stderr or '') .. '\n' .. (res.stdout or ''))
        vim.notify(string.format('%s failed (exit %d): %s', label, res.code, detail), vim.log.levels.ERROR)
      end
    end
    if on_done then
      on_done(res.code)
    end
  end)
end

function M.run_generate()
  local root = M.resolve_target_root()
  local cfg = config.get()
  local _, exp_cfg = expanded_context_for_root(cfg, root)
  if not M.ensure_clean_manifest_and_lock(root, 'pb generate', exp_cfg) then
    return
  end
  local cmd = { cfg.path, 'generate' }
  core.append_cli_context_args(cmd, cfg.include_paths, cfg.config_path, root)
  run_async(cmd, root, function(res)
    if res.already_notified then
      return
    end
    if res.code == 0 then
      vim.notify('pb generate completed.', vim.log.levels.INFO)
    else
      local detail = vim.trim((res.stderr or '') .. '\n' .. (res.stdout or ''))
      vim.notify(string.format('pb generate failed (exit %d): %s', res.code, detail), vim.log.levels.ERROR)
    end
  end)
end

local function populate_quickfix_from_output(title, output, root, include_roots)
  local items = {}
  for line in (output .. '\n'):gmatch('(.-)\r?\n') do
    local d = core.parse_check_diagnostic(line, root, include_roots)
    if d then
      table.insert(items, d)
    end
  end
  vim.fn.setqflist({}, ' ', { title = title, items = items })
  return #items
end

local function handle_diagnostic_cli_exit(title, finding_noun, zero_msg, root, inc_roots, res)
  if res.already_notified then
    return
  end
  local combined = vim.trim((res.stdout or '') .. '\n' .. (res.stderr or ''))
  local count = populate_quickfix_from_output(title, combined, root, inc_roots)
  if count > 0 then
    vim.notify(string.format('%s reported %d %s (see :copen).', title, count, finding_noun), vim.log.levels.WARN)
    vim.cmd('botright copen')
  elseif res.code == 0 then
    vim.notify(zero_msg, vim.log.levels.INFO)
  else
    vim.notify(string.format('%s failed (exit %d): %s', title, res.code, combined), vim.log.levels.ERROR)
  end
end

function M.run_check()
  local root = M.resolve_target_root()
  local cfg = config.get()
  local cmd = { cfg.path, 'check' }
  core.append_cli_context_args(cmd, cfg.include_paths, cfg.config_path, root)

  local exp_incs, exp_cfg = expanded_context_for_root(cfg, root)
  local inc_roots = core.collect_include_roots(root, exp_incs, exp_cfg)

  run_async(cmd, root, function(res)
    handle_diagnostic_cli_exit(
      'pb check',
      'finding(s)',
      'pb check passed with zero findings.',
      root,
      inc_roots,
      res
    )
  end)
end

---@param against? string
function M.run_breaking(against)
  local root = M.resolve_target_root()
  local cfg = config.get()
  local raw_against = (against and against ~= '') and against or cfg.breaking_baseline
  local target_against = core.expand_workspace_var(raw_against, root)
  local cmd = { cfg.path, 'breaking' }
  if target_against ~= '' then
    table.insert(cmd, '--against')
    table.insert(cmd, target_against)
  end
  core.append_cli_context_args(cmd, cfg.include_paths, cfg.config_path, root)

  local exp_incs, exp_cfg = expanded_context_for_root(cfg, root)
  local inc_roots = core.collect_include_roots(root, exp_incs, exp_cfg)

  run_async(cmd, root, function(res)
    handle_diagnostic_cli_exit(
      'pb breaking',
      'breaking finding(s)',
      'pb breaking passed with zero breaking changes.',
      root,
      inc_roots,
      res
    )
  end)
end

function M.stop_pb_lsp()
  vim.lsp.enable('pb', false)
  for _, c in ipairs(vim.lsp.get_clients({ name = 'pb', _uninitialized = true })) do
    if not c:is_stopped() and not c._is_stopping then
      c:stop()
    end
  end
end

function M.restart_lsp()
  M.stop_pb_lsp()
  vim.schedule(function()
    vim.lsp.enable('pb', true)
    vim.notify('pb lsp restarted.', vim.log.levels.INFO)
  end)
end

local subcommands = { 'check', 'breaking', 'generate', 'tidy', 'download', 'test', 'restart' }

function M.register_user_command()
  vim.api.nvim_create_user_command('Pb', function(opts)
    local fargs = opts.fargs
    local sub = fargs[1] or 'check'
    if sub == 'check' then
      M.run_check()
    elseif sub == 'breaking' then
      M.run_breaking(fargs[2])
    elseif sub == 'generate' then
      M.run_generate()
    elseif sub == 'tidy' then
      M.run_dep_verb('tidy')
    elseif sub == 'download' then
      M.run_dep_verb('download')
    elseif sub == 'test' then
      testing.run_buffer_tests(fargs[2])
    elseif sub == 'restart' then
      M.restart_lsp()
    else
      vim.notify(string.format('Unknown :Pb subcommand %q (expected: %s)', sub, table.concat(subcommands, ', ')), vim.log.levels.ERROR)
    end
  end, {
    nargs = '*',
    desc = 'Run pb workflow commands (check, breaking, generate, tidy, download, test, restart)',
    complete = function(arg_lead, cmd_line)
      local parts = vim.split(vim.trim(cmd_line), '%s+')
      if #parts <= 2 and cmd_line:sub(-1) ~= ' ' or #parts == 1 then
        return vim.tbl_filter(function(s)
          return s:find(arg_lead, 1, true) == 1
        end, subcommands)
      end
      return {}
    end,
  })
end

return M
