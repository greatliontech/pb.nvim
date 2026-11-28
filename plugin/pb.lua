if vim.g.loaded_pb_nvim then
  return
end
vim.g.loaded_pb_nvim = 1

require('pb.bootstrap').bootstrap()

if vim.fn.has('nvim-0.11') == 1 and not vim.g.pb_no_auto_enable and require('pb.config').get().auto_enable then
  vim.lsp.enable('pb')
end
