local M = {}

---@class PbConfig
---@field path string
---@field include_paths string[]
---@field config_path string
---@field breaking_baseline string
---@field auto_enable boolean

---@type PbConfig
local defaults = {
  path = 'pb',
  include_paths = {},
  config_path = '',
  breaking_baseline = '',
  auto_enable = true,
}

---@type PbConfig
local current = vim.deepcopy(defaults)

---@param opts? table
---@return PbConfig
function M.set(opts)
  current = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  return current
end

---@return PbConfig
function M.get()
  return current
end

return M
