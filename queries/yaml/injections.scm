;; extends

(block_mapping_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (flow_node
    (plain_scalar
      (string_scalar) @injection.content))
  (#set! injection.language "cel"))

(flow_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (flow_node
    (plain_scalar
      (string_scalar) @injection.content))
  (#set! injection.language "cel"))

(block_mapping_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (flow_node
    [
      (double_quote_scalar) @injection.content
      (single_quote_scalar) @injection.content
    ])
  (#offset! @injection.content 0 1 0 -1)
  (#set! injection.language "cel"))

(flow_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (flow_node
    [
      (double_quote_scalar) @injection.content
      (single_quote_scalar) @injection.content
    ])
  (#offset! @injection.content 0 1 0 -1)
  (#set! injection.language "cel"))

(block_mapping_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (block_node
    (block_scalar) @injection.content
    (#lua-match? @injection.content "^[|>][%-%+1-9][%-%+1-9]")
    (#offset! @injection.content 0 3 0 0))
  (#set! injection.language "cel"))

(block_mapping_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (block_node
    (block_scalar) @injection.content
    (#lua-match? @injection.content "^[|>][%-%+1-9][^%-%+1-9]")
    (#offset! @injection.content 0 2 0 0))
  (#set! injection.language "cel"))

(block_mapping_pair
  key: (flow_node
    (plain_scalar
      (string_scalar) @_key))
  (#any-of? @_key "cel" "replacement_cel")
  value: (block_node
    (block_scalar) @injection.content
    (#lua-match? @injection.content "^[|>][^%-%+1-9]")
    (#offset! @injection.content 0 1 0 0))
  (#set! injection.language "cel"))
