local M = {}

local function is_windows_abs(p)
  return type(p) == 'string' and p:match('^[A-Za-z]:[/\\]') ~= nil
end

local function normalize_win_segments(raw_path)
  local slash = raw_path:gsub('\\', '/')
  local drive = slash:sub(1, 2)
  local rest = slash:sub(3)
  local parts = {}
  for seg in rest:gmatch('[^/]+') do
    if seg == '..' then
      if #parts > 0 then
        table.remove(parts)
      end
    elseif seg ~= '.' and seg ~= '' then
      table.insert(parts, seg)
    end
  end
  if #parts == 0 then
    return drive .. '/'
  end
  return drive .. '/' .. table.concat(parts, '/')
end

local function norm_dir(p)
  if is_windows_abs(p) then
    return normalize_win_segments(p)
  end
  local abs = vim.fs.normalize(vim.fn.fnamemodify(p, ':p')):gsub('/+$', '')
  if abs == '' then
    return '/'
  end
  return abs
end

--- Resolves symlinks on `p` (or its deepest existing ancestor directory when `p`
--- does not yet exist on disk, e.g. a newly created `pb.lock` buffer).
local function real_or_norm(p)
  if is_windows_abs(p) and vim.fn.has('win32') ~= 1 then
    return normalize_win_segments(p)
  end
  local np = norm_dir(p)
  local direct = vim.uv.fs_realpath(np)
  if direct then
    return vim.fs.normalize(direct)
  end
  local suffix = {}
  local cur = np
  while true do
    local parent = vim.fs.dirname(cur)
    if not parent or parent == cur then
      break
    end
    table.insert(suffix, 1, vim.fs.basename(cur))
    local rp = vim.uv.fs_realpath(parent)
    if rp then
      local base = vim.fs.normalize(rp):gsub('/+$', '')
      if base == '' then
        base = '/'
      end
      if base == '/' then
        return '/' .. table.concat(suffix, '/')
      end
      return base .. '/' .. table.concat(suffix, '/')
    end
    cur = parent
  end
  return np
end

---@param raw_path string
---@return string
function M.normalize_fs_key(raw_path)
  if is_windows_abs(raw_path) and vim.fn.has('win32') ~= 1 then
    return normalize_win_segments(raw_path):gsub('/+$', ''):lower()
  end
  local resolved = real_or_norm(raw_path):gsub('/+$', '')
  if resolved == '' then
    resolved = '/'
  end
  if vim.fn.has('win32') == 1 then
    return resolved:lower()
  end
  return resolved
end

local function trim(s)
  return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function unquote_yaml_scalar(raw)
  local t = trim(raw)
  if #t >= 2 and t:sub(1, 1) == "'" and t:sub(-1) == "'" then
    return (t:sub(2, -2):gsub("''", "'"))
  end
  if #t >= 2 and t:sub(1, 1) == '"' and t:sub(-1) == '"' then
    local inner = t:sub(2, -2)
    local out = {}
    local i = 1
    local n = #inner
    while i <= n do
      local ch = inner:sub(i, i)
      if ch == '\\' and i < n then
        local nxt = inner:sub(i + 1, i + 1)
        if nxt == 'n' then
          table.insert(out, '\n')
        elseif nxt == 'r' then
          table.insert(out, '\r')
        elseif nxt == 't' then
          table.insert(out, '\t')
        else
          table.insert(out, nxt)
        end
        i = i + 2
      else
        table.insert(out, ch)
        i = i + 1
      end
    end
    return table.concat(out)
  end
  return t
end

---@param line string
---@return string
function M.strip_unquoted_yaml_comment(line)
  local in_single = false
  local in_double = false
  local i = 1
  local n = #line
  while i <= n do
    local ch = line:sub(i, i)
    if in_single then
      if ch == "'" and line:sub(i + 1, i + 1) == "'" then
        i = i + 2
      else
        if ch == "'" then
          in_single = false
        end
        i = i + 1
      end
    elseif in_double then
      if ch == '\\' then
        i = i + 2
      else
        if ch == '"' then
          in_double = false
        end
        i = i + 1
      end
    else
      if ch == "'" then
        in_single = true
      elseif ch == '"' then
        in_double = true
      elseif ch == '#' and (i == 1 or line:sub(i - 1, i - 1):match('%s') ~= nil) then
        return (line:sub(1, i - 1):gsub('%s+$', ''))
      end
      i = i + 1
    end
  end
  return (line:gsub('%s+$', ''))
end

local function find_unquoted_char(text, target, start_idx)
  local in_single = false
  local in_double = false
  local i = start_idx or 1
  local n = #text
  while i <= n do
    local ch = text:sub(i, i)
    if in_single then
      if ch == "'" and text:sub(i + 1, i + 1) == "'" then
        i = i + 2
      else
        if ch == "'" then
          in_single = false
        end
        i = i + 1
      end
    elseif in_double then
      if ch == '\\' then
        i = i + 2
      else
        if ch == '"' then
          in_double = false
        end
        i = i + 1
      end
    else
      if ch == "'" then
        in_single = true
      elseif ch == '"' then
        in_double = true
      elseif ch == target then
        return i
      end
      i = i + 1
    end
  end
  return nil
end

local function split_flow_yaml_list(inner)
  local out = {}
  local cur = {}
  local in_single = false
  local in_double = false
  local i = 1
  local n = #inner
  while i <= n do
    local ch = inner:sub(i, i)
    if in_single then
      table.insert(cur, ch)
      if ch == "'" and inner:sub(i + 1, i + 1) == "'" then
        table.insert(cur, "'")
        i = i + 1
      elseif ch == "'" then
        in_single = false
      end
    elseif in_double then
      table.insert(cur, ch)
      if ch == '\\' and i < n then
        table.insert(cur, inner:sub(i + 1, i + 1))
        i = i + 1
      elseif ch == '"' then
        in_double = false
      end
    else
      if ch == "'" then
        in_single = true
        table.insert(cur, ch)
      elseif ch == '"' then
        in_double = true
        table.insert(cur, ch)
      elseif ch == ',' then
        local val = unquote_yaml_scalar(table.concat(cur))
        if val ~= '' then
          table.insert(out, val)
        end
        cur = {}
      else
        table.insert(cur, ch)
      end
    end
    i = i + 1
  end
  local tail = unquote_yaml_scalar(table.concat(cur))
  if tail ~= '' then
    table.insert(out, tail)
  end
  return out
end

---@param work_text string
---@return string[]
function M.parse_work_use_dirs(work_text)
  local dirs = {}
  local in_use = false
  local in_flow = false
  local seq_dash_indent = nil
  local flow_buf = ''

  for raw_line in (work_text .. '\n'):gmatch('(.-)\r?\n') do
    local clean = M.strip_unquoted_yaml_comment(raw_line)
    if trim(clean) ~= '' then
      if in_flow then
        local close_idx = find_unquoted_char(clean, ']', 1)
        if close_idx then
          flow_buf = flow_buf .. ' ' .. clean:sub(1, close_idx - 1)
          vim.list_extend(dirs, split_flow_yaml_list(flow_buf))
          in_flow = false
          in_use = false
          flow_buf = ''
        else
          flow_buf = flow_buf .. ' ' .. clean
        end
      else
        local top_key, rhs = clean:match('^([A-Za-z_][A-Za-z0-9_%-]*)%s*:(.*)$')
        if top_key then
          in_use = (top_key == 'use')
          seq_dash_indent = nil
          local trhs = trim(rhs)
          if in_use and trhs:sub(1, 1) == '[' then
            local close_idx = find_unquoted_char(trhs, ']', 2)
            if close_idx then
              vim.list_extend(dirs, split_flow_yaml_list(trhs:sub(2, close_idx - 1)))
              in_use = false
            else
              in_flow = true
              flow_buf = trhs:sub(2)
            end
          end
        elseif in_use then
          local lead, item = clean:match('^(%s*)%-%s*(.*)$')
          if lead then
            if seq_dash_indent == nil then
              seq_dash_indent = #lead
            end
            if #lead == seq_dash_indent and item ~= '' then
              local val = unquote_yaml_scalar(item)
              if val ~= '' then
                table.insert(dirs, val)
              end
            end
          end
        end
      end
    end
  end
  return dirs
end

---@param manifest_text string
---@return string
function M.parse_manifest_root_subdir(manifest_text)
  for raw_line in (manifest_text .. '\n'):gmatch('(.-)\r?\n') do
    local clean = M.strip_unquoted_yaml_comment(raw_line)
    local rhs = clean:match('^root%s*:(.*)$')
    if rhs then
      local val = unquote_yaml_scalar(rhs)
      if val ~= '' then
        return val
      end
    end
  end
  return '.'
end

local function read_file(p)
  local f = io.open(p, 'r')
  if not f then
    return nil
  end
  local s = f:read('*a')
  f:close()
  return s
end

local function is_regular_file(p)
  local st = vim.uv.fs_stat(p)
  return st ~= nil and st.type == 'file'
end

local function is_same_or_subpath(parent_dir, child_dir)
  if parent_dir == child_dir then
    return true
  end
  if parent_dir == '/' then
    return child_dir:sub(1, 1) == '/'
  end
  return child_dir:sub(1, #parent_dir + 1) == (parent_dir .. '/')
end

---@param raw string
---@param workspace_root? string
---@return string
function M.expand_workspace_var(raw, workspace_root)
  local t = trim(raw or '')
  if t == '' or not workspace_root or workspace_root == '' then
    return t
  end
  return (t:gsub('%${workspaceFolder}', function()
    return workspace_root
  end))
end

---@param pb_path string
---@param include_paths string[]
---@param config_path string
---@param workspace_root? string
---@return string[]
function M.build_lsp_cmd(pb_path, include_paths, config_path, workspace_root)
  local cmd = { (pb_path ~= nil and pb_path ~= '') and pb_path or 'pb', 'lsp' }
  M.append_cli_context_args(cmd, include_paths, config_path, workspace_root)
  return cmd
end

---@param args string[]
---@param include_paths string[]
---@param config_path string
---@param workspace_root? string
function M.append_cli_context_args(args, include_paths, config_path, workspace_root)
  for _, raw_inc in ipairs(include_paths or {}) do
    local exp = M.expand_workspace_var(raw_inc, workspace_root)
    if exp ~= '' then
      table.insert(args, '-I')
      table.insert(args, exp)
    end
  end
  local exp_cfg = M.expand_workspace_var(config_path or '', workspace_root)
  if exp_cfg ~= '' then
    table.insert(args, '--config')
    table.insert(args, exp_cfg)
  end
end

--- Walks upward from `start_path` enforcing `REQ-cfg-discovery` (`pb.work` membership
--- and `pb.work` + `pb.yaml` `.` coexistence, else nearest `pb.yaml`).
--- Returns `root_dir, rejected_by_work` where `rejected_by_work` is true when an
--- enclosing `pb.work` exists and rejects `start_path`.
---@param start_path string
---@return string|nil, boolean
function M.discover_project_root(start_path)
  local start_dir = norm_dir(start_path)
  local st = vim.uv.fs_stat(start_dir)
  if not st or st.type ~= 'directory' then
    start_dir = vim.fs.dirname(start_dir)
  end

  local manifest_dirs = {}
  local work_dir = nil
  local cur = start_dir
  while true do
    if is_regular_file(cur .. '/pb.yaml') then
      table.insert(manifest_dirs, cur)
    end
    if is_regular_file(cur .. '/pb.work') then
      work_dir = cur
      break
    end
    local parent = vim.fs.dirname(cur)
    if not parent or parent == cur then
      break
    end
    cur = parent
  end

  if not work_dir then
    return manifest_dirs[1], false
  end

  local work_text = read_file(work_dir .. '/pb.work')
  if not work_text then
    return nil, true
  end
  local use_dirs = M.parse_work_use_dirs(work_text)
  if #use_dirs == 0 then
    return nil, true
  end

  local real_work = real_or_norm(work_dir)
  local real_start = real_or_norm(start_dir)
  local members = {}
  local dot_in_use = false
  for _, u in ipairs(use_dirs) do
    local m = real_or_norm(work_dir .. '/' .. u)
    table.insert(members, m)
    if m == real_work then
      dot_in_use = true
    end
  end
  if is_regular_file(work_dir .. '/pb.yaml') and not dot_in_use then
    return nil, true
  end

  if real_start == real_work then
    return work_dir, false
  end

  local deepest = nil
  for _, m in ipairs(members) do
    if is_same_or_subpath(m, real_start) then
      if not deepest or #m > #deepest then
        deepest = m
      end
    end
  end
  if not deepest then
    return nil, true
  end

  local nearest_manifest = manifest_dirs[1] and real_or_norm(manifest_dirs[1]) or nil
  if nearest_manifest and is_same_or_subpath(deepest, nearest_manifest) and nearest_manifest ~= deepest then
    return nil, true
  end

  return work_dir, false
end

--- Shared buffer/project root resolver used by both `lsp/pb.lua` and `:Pb` commands.
---@param bufnr? integer
---@param explicit_root? string
---@param opts? { fallback_cwd_for_cache?: boolean }
---@return string
function M.resolve_buffer_root(bufnr, explicit_root, opts)
  if type(explicit_root) == 'string' and trim(explicit_root) ~= '' then
    return norm_dir(trim(explicit_root))
  end

  local target_buf = (bufnr and bufnr > 0 and vim.api.nvim_buf_is_valid(bufnr)) and bufnr or vim.api.nvim_get_current_buf()
  local fname = vim.api.nvim_buf_is_valid(target_buf) and vim.api.nvim_buf_get_name(target_buf) or ''

  if fname == '' then
    local cwd = norm_dir(vim.fn.getcwd())
    local discovered, rejected_by_work = M.discover_project_root(cwd)
    if discovered then
      return discovered
    end
    if not rejected_by_work then
      local git_dir = vim.fs.find('.git', { path = cwd, upward = true })[1]
      if git_dir then
        return norm_dir(vim.fs.dirname(git_dir))
      end
    end
    return cwd
  end

  if M.is_cached_readonly_path(fname) then
    local alt = vim.fn.bufnr('#')
    if alt and alt > 0 and vim.api.nvim_buf_is_valid(alt) then
      local alt_clients = vim.lsp.get_clients({ bufnr = alt, name = 'pb' })
      if #alt_clients > 0 and alt_clients[1].config and alt_clients[1].config.root_dir then
        return alt_clients[1].config.root_dir
      end
    end
    local existing = vim.lsp.get_clients({ name = 'pb' })
    if #existing > 0 and existing[1].config and existing[1].config.root_dir then
      return existing[1].config.root_dir
    end
    if opts and opts.fallback_cwd_for_cache then
      local cwd = norm_dir(vim.fn.getcwd())
      local discovered = M.discover_project_root(cwd)
      return discovered or cwd
    end
    return norm_dir(vim.fs.dirname(fname))
  end

  local discovered, rejected_by_work = M.discover_project_root(fname)
  if discovered then
    return discovered
  end
  if rejected_by_work then
    return norm_dir(vim.fs.dirname(fname))
  end
  local git_dir = vim.fs.find('.git', { path = fname, upward = true })[1]
  if git_dir then
    return norm_dir(vim.fs.dirname(git_dir))
  end
  return norm_dir(vim.fs.dirname(fname))
end

---@param target_root string
---@param explicit_config_path? string
---@param extra_work_texts? string[]
---@return string[]
function M.collect_governed_manifests(target_root, explicit_config_path, extra_work_texts)
  local root = norm_dir(target_root)
  local seen = {}
  local out = {}
  local function add(p)
    local np = norm_dir(p)
    if not seen[np] then
      seen[np] = true
      table.insert(out, np)
    end
  end
  add(root .. '/pb.work')
  add(root .. '/pb.yaml')
  local work_text = read_file(root .. '/pb.work')
  if work_text then
    for _, u in ipairs(M.parse_work_use_dirs(work_text)) do
      add(root .. '/' .. u .. '/pb.yaml')
    end
  end
  for _, wt in ipairs(extra_work_texts or {}) do
    for _, u in ipairs(M.parse_work_use_dirs(wt)) do
      add(root .. '/' .. u .. '/pb.yaml')
    end
  end
  if explicit_config_path and trim(explicit_config_path) ~= '' then
    local cp = trim(explicit_config_path)
    if cp:sub(1, 1) == '/' or is_windows_abs(cp) then
      add(cp)
    else
      add(root .. '/' .. cp)
    end
  end
  return out
end

---@param target_root string
---@param extra_includes? string[]
---@param explicit_config_path? string
---@return string[]
function M.collect_include_roots(target_root, extra_includes, explicit_config_path)
  local root = norm_dir(target_root)
  local seen = {}
  local roots = {}
  local function add_unique(d)
    local nd = norm_dir(d)
    if not seen[nd] then
      seen[nd] = true
      table.insert(roots, nd)
    end
  end
  local function add_mod_dir(mod_dir, mf)
    local manifest_file = mf or (mod_dir .. '/pb.yaml')
    local sub = '.'
    local txt = read_file(manifest_file)
    if txt then
      sub = M.parse_manifest_root_subdir(txt)
    end
    add_unique(mod_dir .. '/' .. sub)
  end

  if explicit_config_path and trim(explicit_config_path) ~= '' then
    local cp = trim(explicit_config_path)
    local abs_cfg = (cp:sub(1, 1) == '/' or is_windows_abs(cp)) and norm_dir(cp) or norm_dir(root .. '/' .. cp)
    add_mod_dir(vim.fs.dirname(abs_cfg), abs_cfg)
  end

  local work_text = read_file(root .. '/pb.work')
  if work_text then
    for _, u in ipairs(M.parse_work_use_dirs(work_text)) do
      add_mod_dir(norm_dir(root .. '/' .. u))
    end
  elseif is_regular_file(root .. '/pb.yaml') then
    add_mod_dir(root)
  end

  for _, inc in ipairs(extra_includes or {}) do
    local ti = trim(inc)
    if ti ~= '' then
      local abs_inc = (ti:sub(1, 1) == '/' or is_windows_abs(ti)) and norm_dir(ti) or norm_dir(root .. '/' .. ti)
      add_unique(abs_inc)
    end
  end
  add_unique(root)
  return roots
end

--- Resolves a relative `TestCaseResult.SuiteFile` returned by `pb lsp` (`workspace/executeCommand`
--- for `pb.test` / `pb.test.rule`) against the fallback buffer's ancestor directories and project
--- include roots so quickfix items always point to the real file on disk regardless of `getcwd()`.
---@param suite_file string
---@param fallback_file string
---@param extra_includes? string[]
---@param explicit_config_path? string
---@return string
function M.resolve_suite_file_path(suite_file, fallback_file, extra_includes, explicit_config_path)
  if type(suite_file) ~= 'string' or suite_file == '' then
    return fallback_file
  end
  if is_windows_abs(suite_file) or suite_file:sub(1, 1) == '/' then
    return suite_file
  end

  local cands = {}
  local seen = {}
  local function push_dir(d)
    if not d or d == '' then
      return
    end
    local nd = norm_dir(d)
    if not seen[nd] then
      seen[nd] = true
      table.insert(cands, nd)
    end
  end

  if type(fallback_file) == 'string' and fallback_file ~= '' then
    local fb_dir = norm_dir(vim.fs.dirname(fallback_file))
    local proj_root = M.discover_project_root(fallback_file)
    local cur = fb_dir
    while true do
      push_dir(cur)
      if proj_root and cur == proj_root then
        break
      end
      local parent = vim.fs.dirname(cur)
      if not parent or parent == cur then
        break
      end
      cur = parent
    end
    if proj_root then
      for _, ir in ipairs(M.collect_include_roots(proj_root, extra_includes, explicit_config_path)) do
        push_dir(ir)
      end
    end
  end

  for _, dir in ipairs(cands) do
    local cand = norm_dir(dir .. '/' .. suite_file)
    if is_regular_file(cand) then
      return cand
    end
  end

  if type(fallback_file) == 'string' and fallback_file ~= '' then
    return norm_dir(vim.fs.dirname(fallback_file) .. '/' .. suite_file)
  end
  return suite_file
end

---@param target_root string
---@param dirty_paths string[]
---@return string|nil
function M.find_dirty_lock_conflict(target_root, dirty_paths)
  local lock_cand = is_windows_abs(target_root) and (target_root:gsub('[/\\]+$', '') .. '\\pb.lock')
    or (norm_dir(target_root) .. '/pb.lock')
  local want_key = M.normalize_fs_key(lock_cand)
  for _, dp in ipairs(dirty_paths or {}) do
    if M.normalize_fs_key(dp) == want_key then
      return dp
    end
  end
  return nil
end

---@param fs_path string
---@return boolean
function M.is_cached_readonly_path(fs_path)
  if type(fs_path) ~= 'string' or fs_path == '' then
    return false
  end
  local slash = fs_path:gsub('\\', '/')
  if slash:match('/@v/[^/]+%.dir/') then
    return true
  end
  local hex = slash:match('/wkt/([0-9a-f]+)/')
  if hex and #hex == 24 then
    return true
  end
  return false
end

---@param fs_path string
---@return boolean
function M.is_rule_suite_file(fs_path)
  if type(fs_path) ~= 'string' or fs_path == '' then
    return false
  end
  local base = vim.fs.basename(fs_path:gsub('\\', '/'))
  if not base then
    return false
  end
  return (#base > 11 and base:sub(-11) == '.rules.yaml')
    or (#base > 11 and base:sub(-11) == '_test.proto')
    or (#base > 10 and base:sub(-10) == '.test.yaml')
end

---@param raw any
---@return { passed: integer, failed: integer, cases: { suite_file: string, case_name: string, passed: boolean, failures: string[] }[] }
function M.normalize_test_result(raw)
  if type(raw) ~= 'table' then
    return { passed = 0, failed = 0, cases = {} }
  end
  local passed = tonumber(raw.passed or raw.Passed) or 0
  local failed = tonumber(raw.failed or raw.Failed) or 0
  local raw_cases = type(raw.cases) == 'table' and raw.cases or (type(raw.Cases) == 'table' and raw.Cases or {})
  local cases = {}
  for _, entry in ipairs(raw_cases) do
    if type(entry) == 'table' then
      local fails = {}
      local rf = type(entry.Failures) == 'table' and entry.Failures or (type(entry.failures) == 'table' and entry.failures or {})
      for _, f in ipairs(rf) do
        table.insert(fails, tostring(f))
      end
      table.insert(cases, {
        suite_file = tostring(entry.SuiteFile or entry.suiteFile or ''),
        case_name = tostring(entry.CaseName or entry.caseName or ''),
        passed = not not (entry.Passed ~= nil and entry.Passed or entry.passed),
        failures = fails,
      })
    end
  end
  return { passed = passed, failed = failed, cases = cases }
end

local function default_set_target_file(base_dir)
  local root = norm_dir(base_dir)
  if is_regular_file(root .. '/pb.work') then
    return root .. '/pb.work'
  end
  return root .. '/pb.yaml'
end

local function resolve_diag_file_path(raw_path, base_dir, include_roots)
  if is_windows_abs(raw_path) or raw_path:sub(1, 1) == '/' then
    return raw_path
  end
  local cands = (include_roots and #include_roots > 0) and include_roots or { norm_dir(base_dir) }
  for _, r in ipairs(cands) do
    local cand = norm_dir(r .. '/' .. raw_path)
    if is_regular_file(cand) then
      return cand
    end
  end
  return norm_dir(cands[1] .. '/' .. raw_path)
end

---@param raw_line string
---@param base_dir string
---@param include_roots? string[]
---@return { filename: string, lnum: integer, col: integer, type: string, rule: string, text: string, is_base: boolean }|nil
function M.parse_check_diagnostic(raw_line, base_dir, include_roots)
  if type(raw_line) ~= 'string' then
    return nil
  end
  local trimmed = trim(raw_line)
  if trimmed == '' then
    return nil
  end

  local is_base = false
  if trimmed:sub(-7) == ' [base]' then
    is_base = true
    trimmed = trim(trimmed:sub(1, -8))
  end

  -- 1. Unlocated `target: set` diagnostic: `<error|warning> <RULE>: <message>`
  local u_sev, u_rule, u_msg = trimmed:match('^(%a+)%s+([A-Za-z0-9_.:%-]+):%s+(.+)$')
  if (u_sev == 'error' or u_sev == 'warning') and u_rule and u_msg then
    return {
      filename = default_set_target_file(base_dir),
      lnum = 1,
      col = 1,
      type = u_sev == 'warning' and 'W' or 'E',
      rule = u_rule,
      text = string.format('%s: %s%s', u_rule, is_base and '[baseline] ' or '', u_msg),
      is_base = is_base,
    }
  end

  -- 2. Located diagnostic: `<path>[:<line>[:<col>]]: <error|warning> <RULE>: <message>`
  -- Find the earliest `: <error|warning> <RULE>: ` delimiter so messages containing
  -- `: error CODE: ...` never match greedily into the path prefix.
  local e_idx = trimmed:find(':%s+error%s+[A-Za-z0-9_.:%-]+:%s+')
  local w_idx = trimmed:find(':%s+warning%s+[A-Za-z0-9_.:%-]+:%s+')
  local sep_idx = math.min(e_idx or math.huge, w_idx or math.huge)
  if sep_idx == math.huge or sep_idx <= 1 then
    return nil
  end

  local prefix = trimmed:sub(1, sep_idx - 1)
  local sev, rule, msg = trimmed:sub(sep_idx):match('^:%s+(%a+)%s+([A-Za-z0-9_.:%-]+):%s+(.+)$')
  if not sev or not rule or not msg then
    return nil
  end

  local raw_path = prefix
  local lnum = 1
  local col = 1
  local p_lc, l_lc, c_lc = prefix:match('^(.+):(%d+):(%d+)$')
  if p_lc then
    raw_path = p_lc
    lnum = math.max(1, tonumber(l_lc) or 1)
    col = math.max(1, tonumber(c_lc) or 1)
  else
    local p_l, l_l = prefix:match('^(.+):(%d+)$')
    if p_l then
      raw_path = p_l
      lnum = math.max(1, tonumber(l_l) or 1)
    end
  end

  return {
    filename = resolve_diag_file_path(raw_path, base_dir, include_roots),
    lnum = lnum,
    col = col,
    type = sev == 'warning' and 'W' or 'E',
    rule = rule,
    text = string.format('%s: %s%s', rule, is_base and '[baseline] ' or '', msg),
    is_base = is_base,
  }
end

return M
