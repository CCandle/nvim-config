local api = vim.api
local Tree = require("nui.tree")
local Line = require("nui.line")
local highlight = api.nvim_create_namespace("ProjectTocCurrent")
local M = {}

local levels = { part = 1, chapter = 2, section = 3, subsection = 4, subsubsection = 5,
  paragraph = 6, subparagraph = 7 }
local equivalent = { addpart = "part", addchap = "chapter", addsec = "section" }

local function clean(text)
  return vim.trim((text:gsub("\\protect%s*", ""):gsub("\\ignorespaces%s*", "")
    :gsub("\\relax%s*", ""):gsub("%s+", " ")))
end

-- Read balanced TeX arguments without treating escaped braces as delimiters.
local function argument(text, pos)
  local start = text:find("%S", pos)
  if not start or text:sub(start, start) ~= "{" then return end
  local depth = 1
  pos = start + 1
  while pos <= #text do
    local char = text:sub(pos, pos)
    if char == "\\" then
      pos = pos + 1
    elseif char == "{" then
      depth = depth + 1
    elseif char == "}" then
      depth = depth - 1
      if depth == 0 then return text:sub(start + 1, pos - 1), pos + 1 end
    end
    pos = pos + 1
  end
end

local function compiled_entries(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return end
  local text = "\n" .. table.concat(lines, "\n")
  local entries = {}
  for start in text:gmatch("\n[ \t]*\\contentsline%f[%A]()") do
    local kind, pos = argument(text, start)
    if not pos then return end
    local title = argument(text, pos)
    if not title then return end
    if levels[kind] then
      local prefix = title:match("^%s*\\numberline%f[%A]()")
      local number, after
      if prefix then number, after = argument(title, prefix) end
      if number then number = clean(number:gsub("\\hspace%*?%s*%b{}", "")) end
      entries[#entries + 1] = {
        kind = kind,
        title = clean(after and title:sub(after) or title),
        number = number,
      }
    end
  end
  return entries
end

local function indexed(entries)
  local index, stack = {}, {}
  for _, entry in ipairs(entries) do
    local level = levels[entry.kind]
    while stack[#stack] and levels[stack[#stack].kind] >= level do table.remove(stack) end
    local key = (stack[#stack] and stack[#stack].key or "") .. entry.kind .. ":" .. #entry.title .. ":" .. entry.title
    entry.key = key
    entry.parent = stack[#stack]
    stack[#stack + 1] = entry
    local matches = index[key] or {}
    matches[#matches + 1] = entry
    index[key] = matches
  end
  return index
end

local function same_file(a, b)
  return (vim.uv.fs_realpath(a) or a) == (vim.uv.fs_realpath(b) or b)
end

local function load_source(ctx)
  local active = api.nvim_buf_is_valid(ctx.buf) and vim.b[ctx.buf].vimtex
  if type(active) == "table" and type(active.tex) == "string" and same_file(active.tex, ctx.main) then
    return ctx.buf
  end
  local buf = vim.fn.bufadd(ctx.main)
  vim.fn.bufload(buf)
  return buf
end

local function note_source(view)
  local buf = load_source(view.ctx)
  local result = api.nvim_buf_call(buf, function()
    -- VimTeX's parser cache uses second-resolution mtimes.
    vim.fn["vimtex#cache#close"]("parser_tex")
    local entries, files = {}, {}
    local paths = vim.fn["vimtex#parser#tex#parse_files"](view.ctx.main, { root = view.ctx.root })
    for _, file in ipairs(paths) do
      local ok, lines = pcall(vim.fn.readfile, file)
      if ok then files[file] = lines end
    end
    for _, item in ipairs(vim.fn["vimtex#parser#toc#parse"](view.ctx.main)) do
      local source = (files[item.file] or {})[item.line] or ""
      local kind = source:match("^%s*\\(%a+)")
      kind = equivalent[kind] or kind
      if item.type == "content" and levels[kind] then
        entries[#entries + 1] = {
          kind = kind, title = clean(item.title), file = item.file, line = item.line, source = source,
          id = item.file .. ":" .. item.rank, children = {},
          realfile = vim.uv.fs_realpath(item.file) or item.file,
        }
      end
    end
    local toc
    if vim.b.vimtex then
      local ok, result = pcall(vim.fn.eval, "b:vimtex.compiler.get_file('toc')")
      if ok and result ~= "" then toc = result end
    end
    return { entries, files, toc }
  end)
  return result[1], result[2], result[3]
end

local function is_newer(a, b)
  return a.sec > b.sec or (a.sec == b.sec and a.nsec > b.nsec)
end

local function follow(view, editor)
  if not api.nvim_win_is_valid(view.win) then return end
  local buf = api.nvim_win_get_buf(editor)
  local file = api.nvim_buf_get_name(buf)
  file = vim.uv.fs_realpath(file) or file
  local line = api.nvim_win_get_cursor(editor)[1]
  local current
  for _, entry in ipairs(view.entries or {}) do
    if entry.line <= line and file == entry.realfile then current = entry end
  end
  local row
  while current and not row do
    local _, first = view.tree:get_node(current.id)
    if first and first > 0 then row = first end
    current = current.parent
  end
  api.nvim_buf_clear_namespace(view.buf, highlight, 0, -1)
  if row then
    api.nvim_buf_set_extmark(view.buf, highlight, row - 1, 0, { line_hl_group = "Visual" })
    api.nvim_win_set_cursor(view.win, { row, 0 })
  end
end

local function refresh(view, reload_compiled)
  local ok, entries, files, toc = pcall(note_source, view)
  if not ok then
    vim.notify(tostring(entries), vim.log.levels.WARN, { title = "LaTeX TOC" })
    return
  end
  local source_index = indexed(entries)
  if reload_compiled or not view.snapshot then
    local stat = toc and vim.uv.fs_stat(toc)
    local compiled = stat and compiled_entries(toc)
    if compiled then view.snapshot = { modified = stat.mtime, index = indexed(compiled) } end
    if not stat and reload_compiled then view.snapshot = nil end
  end
  local stale = not view.snapshot
  for file in pairs(files) do
    local stat = vim.uv.fs_stat(file)
    stale = stale or (stat and is_newer(stat.mtime, view.snapshot.modified))
  end
  api.nvim_set_option_value("winbar", stale and " LaTeX TOC · 待编译" or " LaTeX TOC", { win = view.win })

  local roots, folds = {}, {}
  for _, entry in ipairs(view.entries or {}) do
    local node = view.tree:get_node(entry.id)
    folds[entry.key] = node and node:is_expanded()
  end
  for _, entry in ipairs(entries) do
    local matches = view.snapshot and view.snapshot.index[entry.key]
    if matches and #matches == 1 and #source_index[entry.key] == 1 then
      entry.number = matches[1].number
    end
    local children = entry.parent and entry.parent.children or roots
    children[#children + 1] = entry
  end

  local function nodes(items)
    return vim.tbl_map(function(entry) return Tree.Node(entry, nodes(entry.children)) end, items)
  end
  view.entries, view.files = entries, files
  view.tree:set_nodes(#roots > 0 and nodes(roots) or { Tree.Node({ id = "empty", title = "No section headings" }) })
  for _, entry in ipairs(entries) do
    if folds[entry.key] ~= false then view.tree:get_node(entry.id):expand() end
  end
  view.tree:render()
  local editor = require("core.sidebar").editor(view.ctx.tab, view.editor)
  if editor then follow(view, editor) end
end

local function jump(view, node)
  local target = require("core.sidebar").editor(view.ctx.tab, view.editor)
  if not node or not node.file or not target then return end
  local file = vim.fn.bufadd(node.file)
  vim.fn.bufload(file)
  if not api.nvim_buf_is_loaded(file) then return end
  local row = node.line
  local text = api.nvim_buf_get_lines(file, 0, -1, false)
  if text[row] ~= node.source then
    row = nil
    for i, line in ipairs(text) do
      if line == node.source then
        if row then row = nil; break end
        row = i
      end
    end
  end
  if not row then
    vim.notify("Save the source to update the section position", vim.log.levels.INFO)
    return
  end
  api.nvim_set_current_win(target)
  vim.cmd("normal! m'")
  api.nvim_win_set_buf(target, file)
  api.nvim_win_set_cursor(target, { row, 0 })
  vim.cmd("normal! zv")
end

function M.open(ctx)
  local buf = api.nvim_create_buf(false, true)
  local view = { buf = buf, ctx = ctx, editor = ctx.win }
  vim.bo[buf].filetype = "tex-project-toc"
  view.tree = Tree({
    bufnr = buf,
    get_node_id = function(node) return node.id end,
    buf_options = { bufhidden = "wipe" },
    prepare_node = function(node)
      local line = Line()
      local icon = node:has_children() and (node:is_expanded() and "▾ " or "▸ ") or "  "
      line:append(string.rep("  ", node:get_depth() - 1) .. icon, "Comment")
      if node.number and node.number ~= "" then line:append(node.number .. "  ", "Number") end
      line:append(node.title, node.kind == "chapter" and "Title" or "Normal")
      return line
    end,
  })
  view.win = api.nvim_open_win(buf, false, { split = "left", win = -1 })
  vim.wo[view.win].cursorline = true
  vim.wo[view.win].wrap = false
  vim.wo[view.win].number = false
  vim.wo[view.win].relativenumber = false
  vim.wo[view.win].signcolumn = "no"
  vim.wo[view.win].winfixbuf = true

  local function chosen()
    return view.tree:get_node(api.nvim_win_get_cursor(view.win)[1])
  end
  for _, key in ipairs({ "<CR>", "o", "<2-LeftMouse>" }) do
    vim.keymap.set("n", key, function() jump(view, chosen()) end, { buffer = buf, desc = "Jump to section" })
  end
  for _, key in ipairs({ "za", "h", "l" }) do
    vim.keymap.set("n", key, function()
      local node = chosen()
      if not node then return end
      if key == "h" or (key == "za" and node:is_expanded()) then node:collapse() else node:expand() end
      view.tree:render()
    end, { buffer = buf, desc = "Fold or expand sections" })
  end
  vim.keymap.set("n", "r", function() refresh(view, true) end, { buffer = buf, desc = "Refresh LaTeX TOC" })

  local group = api.nvim_create_augroup("ProjectToc" .. buf, {})
  api.nvim_create_autocmd("BufWipeout", {
    group = group, buffer = buf, once = true,
    callback = function() api.nvim_del_augroup_by_id(group) end,
  })
  api.nvim_create_autocmd({ "CursorMoved", "BufEnter" }, {
    group = group,
    callback = function()
      if api.nvim_get_current_tabpage() ~= ctx.tab then return end
      local win = api.nvim_get_current_win()
      if require("core.sidebar").editor(ctx.tab, win) == win then
        view.editor = win
        follow(view, win)
      end
    end,
  })
  api.nvim_create_autocmd("BufWritePost", {
    group = group, pattern = "*.tex",
    callback = function(args)
      local file = api.nvim_buf_get_name(args.buf)
      if view.files and (view.files[file] or vim.startswith(file, ctx.root .. "/")) then
        vim.schedule(function() if api.nvim_win_is_valid(view.win) then refresh(view, false) end end)
      end
    end,
  })
  api.nvim_create_autocmd("User", {
    group = group, pattern = "VimtexEventCompileSuccess",
    callback = function()
      local state = vim.b.vimtex
      if type(state) == "table" and type(state.tex) == "string" and same_file(state.tex, ctx.main) then
        vim.schedule(function() if api.nvim_win_is_valid(view.win) then refresh(view, true) end end)
      end
    end,
  })
  refresh(view, true)
end

return M
