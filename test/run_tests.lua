assert(vim.fn.has('nvim-0.11') == 1, 'pb.nvim test suite requires Neovim >= 0.11')

local script_path = debug.getinfo(1, 'S').source:sub(2)
local repo_root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(script_path, ':p'))))

vim.opt.runtimepath:prepend(repo_root)
vim.cmd('filetype plugin on')

-- Verify ftdetect/pb.lua works standalone (simulating lazy.nvim filetype pre-load before plugin/pb.lua).
dofile(repo_root .. '/ftdetect/pb.lua')
assert(vim.filetype.match({ filename = 'pb.yaml' }) == 'yaml.pb', 'ftdetect/pb.lua must register yaml.pb')
assert(vim.filetype.match({ filename = 'lint/naming.rules.yaml' }) == 'yaml.pb_rules', 'ftdetect/pb.lua must register yaml.pb_rules')
assert(vim.filetype.match({ filename = '.rules.yaml' }) ~= 'yaml.pb_rules', 'stem-less .rules.yaml must not match yaml.pb_rules')
assert(vim.filetype.match({ filename = 'dir/.test.yaml' }) ~= 'yaml.pb_rules', 'stem-less .test.yaml must not match yaml.pb_rules')

dofile(repo_root .. '/plugin/pb.lua')

local commands = require('pb.commands')
local core = require('pb.core')
local pb = require('pb')
local testing = require('pb.testing')

local passed_count = 0

local function test_case(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then
    io.stderr:write(string.format('FAIL %s:\n%s\n', name, err))
    os.exit(1)
  end
  passed_count = passed_count + 1
  io.stdout:write(string.format('ok - %s\n', name))
end

local function assert_eq(got, want, label)
  if not vim.deep_equal(got, want) then
    error(string.format('%s:\n  got:  %s\n  want: %s', label or 'mismatch', vim.inspect(got), vim.inspect(want)))
  end
end

local function resolve_pb_bin()
  if vim.env.PB_BIN and vim.fn.executable(vim.env.PB_BIN) == 1 then
    return vim.env.PB_BIN
  end
  local local_bin = vim.env.HOME .. '/.local/bin/pb'
  if vim.fn.executable(local_bin) == 1 then
    return local_bin
  end
  if vim.fn.executable('pb') == 1 then
    return 'pb'
  end
  return nil
end

test_case('core: build_lsp_cmd, quote-aware parse_work_use_dirs, and stem checks', function()
  assert_eq(core.build_lsp_cmd('', {}, '', '/repo'), { 'pb', 'lsp' })
  assert_eq(
    core.build_lsp_cmd('/bin/pb', { '${workspaceFolder}/api', '  ', '/inc' }, '${workspaceFolder}/pb.yaml', '/repo'),
    { '/bin/pb', 'lsp', '-I', '/repo/api', '-I', '/inc', '--config', '/repo/pb.yaml' }
  )
  assert_eq(
    core.parse_work_use_dirs('use: [\n  ".", # root\n  "payments/v1",\n  orders/v1,\n  "dir[1]",\n  \'it\'\'s/v2\',\n] # trailing\n'),
    { '.', 'payments/v1', 'orders/v1', 'dir[1]', "it's/v2" }
  )
  assert_eq(core.parse_work_use_dirs('use: [".", sub] # inline comment\n'), { '.', 'sub' })
  assert_eq(core.is_rule_suite_file('lint/style.rules.yaml'), true)
  assert_eq(core.is_rule_suite_file('lint/style_test.proto'), true)
  assert_eq(core.is_rule_suite_file('.rules.yaml'), false)
  assert_eq(core.is_rule_suite_file('/dir/_test.proto'), false)
  assert_eq(core.is_rule_suite_file('/dir/.test.yaml'), false)
end)

test_case('core: discover_project_root, symlinks, and directory-named pb.yaml rejection', function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. '/ws/payments/v1/submod', 'p')
  vim.fn.mkdir(tmp .. '/ws/unlisted', 'p')
  vim.fn.writefile({ 'use:', '  - payments/v1' }, tmp .. '/ws/pb.work')
  vim.fn.writefile({ 'module: github.com/acme/payments', 'root: proto' }, tmp .. '/ws/payments/v1/pb.yaml')
  vim.fn.writefile({ 'module: github.com/acme/unlisted' }, tmp .. '/ws/unlisted/pb.yaml')
  vim.fn.writefile({ 'module: github.com/acme/submod' }, tmp .. '/ws/payments/v1/submod/pb.yaml')

  local r1, rej1 = core.discover_project_root(tmp .. '/ws/payments/v1/order.proto')
  assert_eq(r1, vim.fs.normalize(tmp .. '/ws'))
  assert_eq(rej1, false)

  local r_unlisted, rej_unlisted = core.discover_project_root(tmp .. '/ws/unlisted/a.proto')
  assert_eq(r_unlisted, nil)
  assert_eq(rej_unlisted, true)

  local r_nested, rej_nested = core.discover_project_root(tmp .. '/ws/payments/v1/submod/b.proto')
  assert_eq(r_nested, nil)
  assert_eq(rej_nested, true)

  vim.fn.mkdir(tmp .. '/dir_yaml/pb.yaml', 'p')
  local r_dir_yaml = core.discover_project_root(tmp .. '/dir_yaml/a.proto')
  assert_eq(r_dir_yaml, nil)

  vim.fn.mkdir(tmp .. '/bad_coexist/sub', 'p')
  vim.fn.writefile({ 'use:', '  - sub' }, tmp .. '/bad_coexist/pb.work')
  vim.fn.writefile({ 'module: github.com/acme/root' }, tmp .. '/bad_coexist/pb.yaml')
  local r_bad, rej_bad = core.discover_project_root(tmp .. '/bad_coexist')
  assert_eq(r_bad, nil)
  assert_eq(rej_bad, true)

  -- Symlinked root lock-conflict matching (`EvalSymlinks` parity).
  local sym_ws = tmp .. '/sym_ws'
  assert(vim.uv.fs_symlink(tmp .. '/ws', sym_ws))
  assert_eq(
    core.find_dirty_lock_conflict(tmp .. '/ws', { sym_ws .. '/pb.lock' }),
    sym_ws .. '/pb.lock',
    'symlinked pb.lock buffer must match real projectRoot'
  )

  assert_eq(commands.resolve_target_root('/'), '/')

  vim.fn.delete(tmp, 'rf')
end)

test_case('core: non-greedy parse_check_diagnostic, Windows lock conflict, and suite path resolution', function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. '/services/orders/proto/acme/v1', 'p')
  vim.fn.mkdir(tmp .. '/services/orders/rules', 'p')
  vim.fn.writefile({ 'use:', '  - services/orders' }, tmp .. '/pb.work')
  vim.fn.writefile({ 'module: github.com/acme/orders', 'root: proto' }, tmp .. '/services/orders/pb.yaml')
  local item_proto = vim.fs.normalize(tmp .. '/services/orders/proto/acme/v1/item.proto')
  local suite_yaml = vim.fs.normalize(tmp .. '/services/orders/rules/style.test.yaml')
  local rules_yaml = vim.fs.normalize(tmp .. '/services/orders/rules/style.rules.yaml')
  vim.fn.writefile({ 'syntax = "proto3";' }, item_proto)
  vim.fn.writefile({ 'cases: []' }, suite_yaml)
  vim.fn.writefile({ 'celEnv: 1' }, rules_yaml)

  local inc_roots = core.collect_include_roots(tmp)
  local d1 = core.parse_check_diagnostic(
    'acme/v1/item.proto:14:3: error FIELD_NO_DELETE: a field was deleted [base]',
    tmp,
    inc_roots
  )
  assert_eq(d1, {
    filename = item_proto,
    lnum = 14,
    col = 3,
    type = 'E',
    rule = 'FIELD_NO_DELETE',
    text = 'FIELD_NO_DELETE: [baseline] a field was deleted',
    is_base = true,
  })

  -- Message itself contains `: error CODE: ...` after a `warning` severity!
  local d_embedded = core.parse_check_diagnostic(
    'acme/v1/item.proto:5:2: warning DOC_FMT: avoid: error CODE: details',
    tmp,
    inc_roots
  )
  assert_eq(d_embedded, {
    filename = item_proto,
    lnum = 5,
    col = 2,
    type = 'W',
    rule = 'DOC_FMT',
    text = 'DOC_FMT: avoid: error CODE: details',
    is_base = false,
  })

  local d_set = core.parse_check_diagnostic(
    'error RPC_REQUEST_RESPONSE_UNIQUE: every request and response is used by one rpc',
    tmp,
    inc_roots
  )
  assert_eq(d_set.filename, vim.fs.normalize(tmp .. '/pb.work'))
  assert_eq(d_set.rule, 'RPC_REQUEST_RESPONSE_UNIQUE')

  local d_win = core.parse_check_diagnostic('C:\\repo\\acme\\v1\\item.proto:5:2: warning RULE_X: warn msg', 'C:\\repo')
  assert_eq(d_win.filename, 'C:\\repo\\acme\\v1\\item.proto')
  assert_eq(d_win.lnum, 5)
  assert_eq(d_win.col, 2)
  assert_eq(d_win.type, 'W')

  assert_eq(
    core.find_dirty_lock_conflict('C:\\Users\\dev\\sub\\..\\proj', { 'c:/users/dev/proj/pb.lock' }),
    'c:/users/dev/proj/pb.lock'
  )
  assert_eq(
    core.resolve_suite_file_path('style.test.yaml', rules_yaml),
    suite_yaml
  )
  assert_eq(
    core.is_cached_readonly_path('/tmp/custom_pbcache/wkt/0123456789abcdef01234567/google/protobuf/timestamp.proto'),
    true
  )
  assert_eq(
    core.is_cached_readonly_path('C:\\Cache\\github.com\\acme\\mod\\@v\\v1.0.0.h1_abc.dir\\a.proto'),
    true
  )
  assert_eq(core.is_cached_readonly_path('/repo/proto/wkt/wrapper.proto'), false)

  vim.fn.delete(tmp, 'rf')
end)

test_case('treesitter queries, block-scalar header pattern rules, and vimdoc parse without errors', function()
  for _, rel in ipairs({ 'queries/proto/highlights.scm', 'queries/yaml/injections.scm' }) do
    local lines = vim.fn.readfile(repo_root .. '/' .. rel)
    local text = table.concat(lines, '\n') .. '\n'
    local parser = vim.treesitter.get_string_parser(text, 'query')
    local tree = parser:parse()[1]
    assert(not tree:root():has_error(), 'Tree-sitter query has syntax error: ' .. rel)
  end

  -- Verify the exact 1/2/3-byte block-scalar header Lua patterns partition mutually exclusively.
  local p3 = '^[|>][%-%+1-9][%-%+1-9]'
  local p2 = '^[|>][%-%+1-9][^%-%+1-9]'
  local p1 = '^[|>][^%-%+1-9]'
  local function header_offset(sample)
    local m3 = sample:match(p3) ~= nil
    local m2 = sample:match(p2) ~= nil
    local m1 = sample:match(p1) ~= nil
    local hits = (m3 and 1 or 0) + (m2 and 1 or 0) + (m1 and 1 or 0)
    assert_eq(hits, 1, 'exactly one block-scalar pattern must match: ' .. sample)
    return m3 and 3 or (m2 and 2 or 1)
  end
  assert_eq(header_offset('|\n  message.name != ""'), 1)
  assert_eq(header_offset('| # comment\n  true'), 1)
  assert_eq(header_offset('|-\n  message.name != ""'), 2)
  assert_eq(header_offset('>+\n  message.name != ""'), 2)
  assert_eq(header_offset('|2\n  message.name != ""'), 2)
  assert_eq(header_offset('|-2\n  message.name != ""'), 3)
  assert_eq(header_offset('>+4 # comment\n  true'), 3)

  if pcall(vim.treesitter.language.inspect, 'yaml') then
    local yaml_src = table.concat({
      'rules:',
      '  - id: R1',
      '    cel: |-',
      '      message.name != ""',
      '  - id: R2',
      '    message: { cel: "field.number > 0" }',
      '',
    }, '\n')
    local q_text = table.concat(vim.fn.readfile(repo_root .. '/queries/yaml/injections.scm'), '\n')
    local query = vim.treesitter.query.parse('yaml', q_text)
    local y_parser = vim.treesitter.get_string_parser(yaml_src, 'yaml')
    local root = y_parser:parse()[1]:root()
    local injected = {}
    for _, match, metadata in query:iter_matches(root, yaml_src, 0, -1) do
      for id, nodes in pairs(match) do
        if query.captures[id] == 'injection.content' then
          local node = type(nodes) == 'table' and nodes[1] or nodes
          local r = vim.treesitter.get_range(node, yaml_src, metadata[id])
          local text_slice = yaml_src:sub(r[3] + 1, r[6])
          table.insert(injected, vim.trim(text_slice))
        end
      end
    end
    assert_eq(injected, { 'message.name != ""', 'field.number > 0' })
  end

  local doc_text = table.concat(vim.fn.readfile(repo_root .. '/doc/pb.txt'), '\n') .. '\n'
  local doc_parser = vim.treesitter.get_string_parser(doc_text, 'vimdoc')
  local doc_tree = doc_parser:parse()[1]
  assert(not doc_tree:root():has_error(), 'doc/pb.txt has vimdoc syntax error')
end)

test_case('unsaved pb.work member discovery, missing binary handling, and warning-only :Pb check', function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. '/ws/svc_a', 'p')
  vim.fn.mkdir(tmp .. '/ws/svc_b', 'p')
  vim.fn.writefile({ 'use:', '  - svc_a' }, tmp .. '/ws/pb.work')
  vim.fn.writefile({ 'module: github.com/acme/a' }, tmp .. '/ws/svc_a/pb.yaml')
  vim.fn.writefile({ 'module: github.com/acme/b' }, tmp .. '/ws/svc_b/pb.yaml')

  -- Edit pb.work in memory to add svc_b AND mark svc_b/pb.yaml modified without saving either.
  vim.cmd('edit ' .. vim.fn.fnameescape(tmp .. '/ws/pb.work'))
  local work_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(work_buf, 0, -1, false, { 'use:', '  - svc_a', '  - svc_b' })
  vim.fn.writefile({ 'use:', '  - svc_a' }, tmp .. '/ws/pb.work') -- keep disk stale, save work_buf clean? Wait: test when work_buf is clean OR modified!
  vim.bo[work_buf].modified = false -- simulate unsaved or buffer-resident new member even before write!

  vim.cmd('edit ' .. vim.fn.fnameescape(tmp .. '/ws/svc_b/pb.yaml'))
  local svcb_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(svcb_buf, 0, -1, false, { 'module: github.com/acme/b_edited' })
  assert_eq(vim.bo[svcb_buf].modified, true)

  -- In headless mode, ensure_clean_manifest_and_lock must detect dirty svc_b/pb.yaml via open pb.work buffer!
  assert_eq(commands.ensure_clean_manifest_and_lock(tmp .. '/ws', 'pb dep tidy'), false)
  vim.cmd('silent! %bwipeout!')

  -- Missing executable should report clean error via callback without throwing ENOENT.
  pb.setup({ path = tmp .. '/nonexistent-pb-bin', auto_enable = false })
  local exit_code = nil
  commands.run_dep_verb('tidy', tmp .. '/ws', function(code)
    exit_code = code
  end)
  assert(vim.wait(2000, function()
    return exit_code ~= nil
  end, 20))
  assert_eq(exit_code, 127)

  -- Warning-only exit 0 from `pb check` must still populate quickfix and open copen!
  local fake_pb = tmp .. '/fake-pb.sh'
  vim.fn.writefile({
    '#!/usr/bin/env sh',
    'echo "svc_a/pb.yaml:1:1: warning DEPRECATED_OPT: warning finding"',
    'exit 0',
  }, fake_pb)
  vim.uv.fs_chmod(fake_pb, tonumber('755', 8))
  pb.setup({ path = fake_pb, auto_enable = false })
  vim.fn.setqflist({}, 'r')
  vim.cmd('cclose')
  vim.cmd('edit ' .. vim.fn.fnameescape(tmp .. '/ws/pb.work'))
  commands.run_check()
  assert(vim.wait(3000, function()
    return #vim.fn.getqflist() == 1
  end, 20), 'warning-only exit 0 must populate quickfix')
  assert_eq(vim.fn.getqflist()[1].type, 'W')
  vim.cmd('cclose')

  -- Also exercise `:Pb breaking` (`commands.run_breaking`) with baseline expansion and diagnostic output!
  local fake_breaking = tmp .. '/fake-breaking.sh'
  vim.fn.writefile({
    '#!/usr/bin/env sh',
    'echo "svc_a/pb.yaml:2:1: error FIELD_NO_DELETE: field deleted [base]"',
    'exit 1',
  }, fake_breaking)
  vim.uv.fs_chmod(fake_breaking, tonumber('755', 8))
  pb.setup({ path = fake_breaking, breaking_baseline = '${workspaceFolder}/.baseline', auto_enable = false })
  vim.fn.setqflist({}, 'r')
  commands.run_breaking()
  assert(vim.wait(3000, function()
    return #vim.fn.getqflist() == 1
  end, 20), 'run_breaking must populate quickfix')
  assert_eq(vim.fn.getqflist()[1].type, 'E')
  assert(vim.fn.getqflist()[1].text:find('%[baseline%]') ~= nil)
  vim.cmd('cclose')
  vim.cmd('silent! %bwipeout!')
  vim.fn.delete(tmp, 'rf')
end)

test_case('live pb lsp Neovim session: auto_enable=false guard, dynamic setup(), utf-8, WKT jump, and quickfix suite path', function()
  local pb_bin = resolve_pb_bin()
  if not pb_bin then
    assert(not vim.env.CI, 'pb binary must be installed in CI')
    return
  end

  local tmp = vim.fn.tempname()
  local cache_dir = tmp .. '/custom_pbcache'
  local ws_dir = tmp .. '/workspace'
  local other_cwd = tmp .. '/unrelated_cwd'
  vim.env.PBCACHE = cache_dir
  vim.fn.mkdir(ws_dir .. '/acme/v1', 'p')
  vim.fn.mkdir(ws_dir .. '/rules', 'p')
  vim.fn.mkdir(other_cwd, 'p')
  local orig_cwd = vim.fn.getcwd()
  vim.cmd('cd ' .. vim.fn.fnameescape(other_cwd))

  vim.fn.writefile({
    'module: github.com/acme/demo',
    'deps:',
    '  github.com/example/unpinned: v1.0.0',
  }, ws_dir .. '/pb.yaml')

  vim.fn.writefile({
    'celEnv: 1',
    'rules:',
    '  - id: MSG_PASCAL',
    '    kind: lint',
    '    target: message',
    '    severity: error',
    "    cel: case(message.name, 'pascal') == message.name",
    '    message: message names must be PascalCase',
  }, ws_dir .. '/rules/style.rules.yaml')

  vim.fn.writefile({
    'cases:',
    '  - name: bad_message_fails',
    '    files:',
    '      acme/v1/x.proto: |',
    '        syntax = "proto3";',
    '        package acme.v1;',
    '        message bad_name {}',
    '    want:',
    '      - rule: MSG_PASCAL',
    '        path: acme/v1/x.proto',
    '        line: 3',
    '        message: message names must be PascalCase',
  }, ws_dir .. '/rules/style.test.yaml')

  vim.fn.writefile({
    'syntax = "proto3";',
    'package acme.v1;',
    '',
    'message Money {',
    '  string currency_code = 1;',
    '}',
  }, ws_dir .. '/acme/v1/money.proto')

  vim.fn.writefile({
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message Order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '  Order parent = 2;',
    '}',
  }, ws_dir .. '/acme/v1/order.proto')

  -- 1. Verify setup({ auto_enable = false }) prevents pb lsp from attaching!
  pb.setup({ path = pb_bin, auto_enable = false })
  vim.cmd('edit ' .. vim.fn.fnameescape(ws_dir .. '/pb.yaml'))
  local pb_yaml_buf = vim.api.nvim_get_current_buf()
  vim.wait(300)
  assert_eq(#vim.lsp.get_clients({ name = 'pb', _uninitialized = true }), 0, 'auto_enable=false must not spawn pb lsp')

  -- 2. Re-enable via setup({ path = pb_bin, auto_enable = true }) on already-open buffer!
  pb.setup({ path = pb_bin, auto_enable = true })
  local attached = vim.wait(8000, function()
    return #vim.lsp.get_clients({ bufnr = pb_yaml_buf, name = 'pb' }) > 0
  end, 50)
  assert(attached, 'pb lsp failed to attach to already-open pb.yaml after setup()')

  local client = vim.lsp.get_clients({ bufnr = pb_yaml_buf, name = 'pb' })[1]
  assert_eq(client.offset_encoding, 'utf-8', 'Neovim and pb lsp must negotiate utf-8 position encoding')
  assert_eq(
    client.server_capabilities.executeCommandProvider.commands,
    { 'pb.test', 'pb.test.rule', 'pb.dep.tidy', 'pb.dep.download' }
  )
  assert_eq(client.server_capabilities.documentHighlightProvider, true)
  assert_eq(client.server_capabilities.selectionRangeProvider, true)
  assert(vim.tbl_contains(client.server_capabilities.completionProvider.triggerCharacters, '['))
  assert(vim.tbl_contains(client.server_capabilities.completionProvider.triggerCharacters, '{'))

  -- Wait for `unpinned` diagnostic on pb.yaml.
  local got_unpinned = vim.wait(8000, function()
    for _, d in ipairs(vim.diagnostic.get(pb_yaml_buf)) do
      if tostring(d.code) == 'unpinned' then
        return true
      end
    end
    return false
  end, 50)
  assert(got_unpinned, 'expected unpinned diagnostic on pb.yaml')

  -- Verify dirty pb.lock buffer blocks tidy/generate mutations.
  vim.cmd('edit ' .. vim.fn.fnameescape(ws_dir .. '/pb.lock'))
  local lock_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(lock_buf, 0, -1, false, { 'version: 1' })
  assert_eq(vim.bo[lock_buf].modified, true)
  assert_eq(commands.ensure_clean_manifest_and_lock(ws_dir, 'pb dep tidy'), false)
  vim.cmd('bwipeout!')

  -- Update pb.yaml on disk without unpinned dep, open order.proto, and test WKT definition jump.
  vim.fn.writefile({
    'module: github.com/acme/demo',
    'rulesets:',
    '  custom: ./rules',
    'lint:',
    '  enable:',
    '    - custom:MSG_PASCAL',
  }, ws_dir .. '/pb.yaml')
  vim.cmd('edit! ' .. vim.fn.fnameescape(ws_dir .. '/pb.yaml'))
  vim.cmd('edit ' .. vim.fn.fnameescape(ws_dir .. '/acme/v1/order.proto'))
  local proto_buf = vim.api.nvim_get_current_buf()

  local cleared = vim.wait(8000, function()
    return #vim.diagnostic.get(pb_yaml_buf) == 0
      and #vim.lsp.get_clients({ bufnr = proto_buf, name = 'pb' }) > 0
  end, 50)
  assert(cleared, 'expected pb.yaml diagnostics to clear and proto_buf to attach')

  -- Verify top-level `rulesets:` rule `custom:MSG_PASCAL` actively evaluates and reports on proto_buf.
  vim.api.nvim_buf_set_lines(proto_buf, 0, -1, false, {
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message bad_order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '}',
  })
  local got_custom_lint = vim.wait(5000, function()
    for _, d in ipairs(vim.diagnostic.get(proto_buf)) do
      if tostring(d.code) == 'custom:MSG_PASCAL' then
        return true
      end
    end
    return false
  end, 50)
  assert(got_custom_lint, 'expected live custom:MSG_PASCAL diagnostic from top-level rulesets:')
  vim.api.nvim_buf_set_lines(proto_buf, 0, -1, false, {
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message Order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '  Order parent = 2;',
    '}',
  })
  vim.bo[proto_buf].modified = false
  assert(vim.wait(5000, function()
    return #vim.diagnostic.get(proto_buf) == 0
  end, 50), 'expected custom:MSG_PASCAL diagnostic to clear after restoring PascalCase message')

  local def_res = nil
  client:request('textDocument/definition', {
    textDocument = { uri = vim.uri_from_bufnr(proto_buf) },
    position = { line = 4, character = 18 },
  }, function(err, result)
    assert(not err, vim.inspect(err))
    def_res = result
  end, proto_buf)
  assert(vim.wait(5000, function()
    return def_res ~= nil
  end, 50), 'timed out waiting for WKT definition')
  local loc = vim.islist(def_res) and def_res[1] or def_res
  local wkt_path = vim.uri_to_fname(loc.uri)
  assert_eq(core.is_cached_readonly_path(wkt_path), true)
  vim.cmd('edit ' .. vim.fn.fnameescape(wkt_path))
  assert_eq(vim.bo.readonly, true)
  assert_eq(vim.bo.modifiable, false)

  -- Verify documentHighlight, selectionRange, auto-import completion, and missing-import QuickFix on proto_buf.
  local hl_res = nil
  client:request('textDocument/documentHighlight', {
    textDocument = { uri = vim.uri_from_bufnr(proto_buf) },
    position = { line = 3, character = 10 },
  }, function(err, result)
    assert(not err, vim.inspect(err))
    hl_res = result
  end, proto_buf)
  assert(vim.wait(5000, function()
    return hl_res ~= nil
  end, 50))
  assert(#hl_res >= 2, 'documentHighlight on Order must highlight declaration and field reference')

  local sel_res = nil
  client:request('textDocument/selectionRange', {
    textDocument = { uri = vim.uri_from_bufnr(proto_buf) },
    positions = { { line = 4, character = 18 } },
  }, function(err, result)
    assert(not err, vim.inspect(err))
    sel_res = result
  end, proto_buf)
  assert(vim.wait(5000, function()
    return sel_res ~= nil
  end, 50))
  assert(#sel_res == 1 and sel_res[1].parent ~= nil, 'selectionRange must return nested parent ranges')

  vim.api.nvim_buf_set_lines(proto_buf, 0, -1, false, {
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message Order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '  Mon',
    '}',
  })
  local comp_res = nil
  client:request('textDocument/completion', {
    textDocument = { uri = vim.uri_from_bufnr(proto_buf) },
    position = { line = 5, character = 5 },
  }, function(err, result)
    assert(not err, vim.inspect(err))
    comp_res = result
  end, proto_buf)
  assert(vim.wait(5000, function()
    return comp_res ~= nil
  end, 50))
  local comp_items = vim.islist(comp_res) and comp_res or (comp_res.items or {})
  local money_item = nil
  for _, it in ipairs(comp_items) do
    if it.label == 'Money' then
      money_item = it
      break
    end
  end
  assert(money_item ~= nil, 'completion must offer unimported sibling message Money')
  local has_import_edit = false
  for _, ed in ipairs(money_item.additionalTextEdits or {}) do
    if ed.newText and ed.newText:find('import "acme/v1/money.proto";', 1, true) then
      has_import_edit = true
      break
    end
  end
  assert(has_import_edit, 'Money completion must carry auto-import additionalTextEdits')

  vim.api.nvim_buf_set_lines(proto_buf, 0, -1, false, {
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message Order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '  Money total = 2;',
    '}',
  })
  local pdiag = nil
  assert(vim.wait(5000, function()
    for _, d in ipairs(vim.diagnostic.get(proto_buf)) do
      if d.message and d.message:find('Money', 1, true) then
        pdiag = d
        return true
      end
    end
    return false
  end, 50), 'expected unresolved Money diagnostic on proto_buf')
  local ca_res = nil
  client:request('textDocument/codeAction', {
    textDocument = { uri = vim.uri_from_bufnr(proto_buf) },
    range = {
      start = { line = pdiag.lnum, character = pdiag.col },
      ['end'] = { line = pdiag.end_lnum, character = pdiag.end_col },
    },
    context = { diagnostics = {} },
  }, function(err, result)
    assert(not err, vim.inspect(err))
    ca_res = result
  end, proto_buf)
  assert(vim.wait(5000, function()
    return ca_res ~= nil
  end, 50))
  local has_import_qf = false
  for _, act in ipairs(ca_res) do
    if act.title == 'Import "acme/v1/money.proto"' then
      has_import_qf = true
      break
    end
  end
  assert(has_import_qf, 'missing-import diagnostic must offer Import "acme/v1/money.proto" QuickFix')

  vim.api.nvim_buf_set_lines(proto_buf, 0, -1, false, {
    'syntax = "proto3";',
    'package acme.v1;',
    'import "google/protobuf/timestamp.proto";',
    'message Order {',
    '  google.protobuf.Timestamp created_at = 1;',
    '  Order parent = 2;',
    '}',
  })
  vim.bo[proto_buf].modified = false
  assert(vim.wait(5000, function()
    return #vim.diagnostic.get(proto_buf) == 0
  end, 50))

  -- Open style.rules.yaml while getcwd() is `other_cwd` and verify quickfix resolves `rules/style.test.yaml`!
  vim.cmd('edit ' .. vim.fn.fnameescape(ws_dir .. '/rules/style.rules.yaml'))
  local rules_buf = vim.api.nvim_get_current_buf()
  assert(vim.wait(5000, function()
    return #vim.lsp.get_clients({ bufnr = rules_buf, name = 'pb' }) > 0
  end, 50))

  local suite_norm = nil
  testing.run_buffer_tests(nil, rules_buf, function(err, norm)
    assert(not err, vim.inspect(err))
    suite_norm = norm
  end)
  assert(vim.wait(5000, function()
    return suite_norm ~= nil
  end, 50))
  assert_eq(suite_norm.passed, 1)
  assert_eq(suite_norm.failed, 0)

  -- Modify rules_buf in memory WITHOUT saving and verify `pb.test.rule` sees the unsaved edit
  -- AND resolves relative `SuiteFile` (`style.test.yaml`) to `ws_dir/rules/style.test.yaml` even when `getcwd() == other_cwd`!
  local lines = vim.api.nvim_buf_get_lines(rules_buf, 0, -1, false)
  for idx, l in ipairs(lines) do
    lines[idx] = l:gsub("case%(message%.name, 'pascal'%) == message%.name", "message.name != ''")
  end
  vim.api.nvim_buf_set_lines(rules_buf, 0, -1, false, lines)

  local broken_norm = nil
  testing.run_buffer_tests('MSG_PASCAL', rules_buf, function(err, norm)
    assert(not err, vim.inspect(err))
    broken_norm = norm
  end)
  assert(vim.wait(5000, function()
    return broken_norm ~= nil
  end, 50))
  assert_eq(broken_norm.passed, 0)
  assert_eq(broken_norm.failed, 1)
  local qf = vim.fn.getqflist()
  assert(#qf >= 1, 'quickfix list must contain rule test failure')
  local qf_path = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.bufname(qf[1].bufnr), ':p'))
  assert_eq(qf_path, vim.fs.normalize(ws_dir .. '/rules/style.test.yaml'))
  vim.cmd('cclose')

  -- Verify healthcheck runs without throwing.
  require('pb.health').check()

  client:stop()
  vim.wait(2000, function()
    return client:is_stopped()
  end, 50)
  vim.cmd('cd ' .. vim.fn.fnameescape(orig_cwd))
  vim.cmd('silent! %bwipeout!')
  vim.fn.delete(tmp, 'rf')
end)

io.stdout:write(string.format('PASS (%d suites)\n', passed_count))
