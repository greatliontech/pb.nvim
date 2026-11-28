local M = {}

local filetypes_registered = false
local bootstrapped = false

local function has_nonempty_stem(path, suffix)
  local base = vim.fs.basename(path)
  return base ~= nil and #base > #suffix and base:sub(-#suffix) == suffix
end

function M.setup_filetypes()
  if filetypes_registered then
    return
  end
  filetypes_registered = true

  vim.filetype.add({
    extension = {
      proto = 'proto',
    },
    filename = {
      ['pb.yaml'] = 'yaml.pb',
      ['pb.work'] = 'yaml.pb',
      ['pb.lock'] = 'yaml.pb',
    },
    pattern = {
      ['.*%.rules%.yaml'] = function(path)
        if has_nonempty_stem(path, '.rules.yaml') then
          return 'yaml.pb_rules'
        end
      end,
      ['.*%.test%.yaml'] = function(path)
        if has_nonempty_stem(path, '.test.yaml') then
          return 'yaml.pb_rules'
        end
      end,
    },
  })

  pcall(vim.treesitter.language.register, 'yaml', { 'yaml.pb', 'yaml.pb_rules' })
end

local function mark_readonly_if_cached(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= '' and require('pb.core').is_cached_readonly_path(name) then
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].readonly = true
  end
end

function M.bootstrap()
  M.setup_filetypes()
  if bootstrapped then
    return
  end
  bootstrapped = true

  local group = vim.api.nvim_create_augroup('PbNvim', { clear = true })
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufEnter' }, {
    group = group,
    callback = function(ev)
      mark_readonly_if_cached(ev.buf)
    end,
  })

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    mark_readonly_if_cached(b)
  end

  require('pb.commands').register_user_command()
end

return M
