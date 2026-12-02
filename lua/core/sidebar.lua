local settings = require("core.settings")
local config = settings.sidebar
local api = vim.api
local M = {}
local tabs = {}
local panels = {}
local documents = {}

for _, panel in ipairs(config.panels) do
  assert(not panels[panel.id], "Duplicate sidebar panel: " .. panel.id)
  panels[panel.id] = panel
end

local function normalize(path)
  path = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
  return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

local projects = {}
for root, profile in pairs(config.projects) do
  projects[normalize(root)] = profile
end

local function is_split(win)
  return api.nvim_win_is_valid(win) and api.nvim_win_get_config(win).relative == ""
    and not api.nvim_win_get_config(win).external
end

local function matches(panel, win)
  if not is_split(win) then return false end
  local buf = api.nvim_win_get_buf(win)
  return vim.bo[buf].filetype == panel.ft and (not panel.match or panel.match(buf, win))
end

local function scan(tab)
  local wins = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    for _, panel in ipairs(config.panels) do
      if matches(panel, win) then
        wins[panel.id] = win
        break
      end
    end
  end
  return wins
end

local function editor(win)
  if not is_split(win) then return false end
  local buf = api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype ~= "" then return false end
  for _, panel in ipairs(config.panels) do
    if matches(panel, win) then return false end
  end
  return true
end

function M.editor(tab, preferred)
  if preferred and editor(preferred) and api.nvim_win_get_tabpage(preferred) == tab then
    return preferred
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    if editor(win) then return win end
  end
end

local function document_in(dir)
  if not settings.plugins.latex then return end
  for _, name in ipairs(vim.g.vimtex_main_names or { "main", "master", "index" }) do
    local file = vim.fs.joinpath(dir, name .. ".tex")
    if vim.fn.filereadable(file) == 1 then return file end
  end
end

local function context(tab, win)
  local buf = api.nvim_win_get_buf(win)
  local name = api.nvim_buf_get_name(buf)
  local cwd = normalize(vim.fn.getcwd(-1, vim.fn.tabpagenr()))
  local tex = settings.plugins.latex and vim.b[buf].vimtex
  local main = type(tex) == "table" and type(tex.tex) == "string" and normalize(tex.tex) or nil
  local texroot = main and vim.fs.dirname(main)
  if texroot then documents[texroot] = main end
  local dir = cwd
  if name ~= "" then
    local stat = vim.uv.fs_stat(name)
    dir = normalize(stat and stat.type == "directory" and name or vim.fs.dirname(name))
  end
  local root, profile

  while dir do
    local local_main = documents[dir] or document_in(dir)
    if projects[dir] or local_main or vim.uv.fs_stat(vim.fs.joinpath(dir, ".git")) then
      root, main = dir, local_main or main
      profile = projects[dir]
      break
    end
    if name == "" then break end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end

  root = root or texroot or cwd
  return {
    tab = tab, win = win, buf = buf, root = root, main = main,
    profile = profile or (main and "tex" or "default"),
  }
end

local function available(state, id)
  return panels[id] and (id ~= "latex_toc" or state.ctx.main ~= nil)
    and vim.tbl_contains(config.profiles[state.profile] or {}, id)
end

local function selection(state)
  local ids = state.history[state.ctx.root .. "\n" .. state.profile]
  if not ids then
    ids = {}
    for _, id in ipairs(config.profiles[state.profile] or {}) do
      if available(state, id) then ids[id] = true end
    end
  end
  return vim.deepcopy(ids)
end

local function remember(state, ids)
  if next(ids) then state.history[state.ctx.root .. "\n" .. state.profile] = ids end
end

local function actual_ids(state)
  local ids = {}
  for id in pairs(scan(state.ctx.tab)) do ids[id] = true end
  return ids
end

local function update_state()
  local tab = api.nvim_get_current_tabpage()
  local state = tabs[tab] or { history = {}, wins = {} }
  tabs[tab] = state
  if state.busy then return state end
  local current = api.nvim_get_current_win()
  local win = editor(current) and current or M.editor(tab, state.ctx and state.ctx.win)
  if not win then return state end
  local old = state.ctx
  local name = api.nvim_buf_get_name(api.nvim_win_get_buf(win))
  if old and name == "" and vim.bo[api.nvim_win_get_buf(win)].filetype == "" then
    state.ctx.win = win
  else
    state.ctx = context(tab, win)
  end
  state.profile = state.override or state.ctx.profile
  return state, old
end

local function operate(state, desired, reopen)
  if not state.ctx or state.busy then return end
  state.busy = true
  local ctx = state.ctx
  local ok, err = pcall(function()
    local wins = scan(ctx.tab)
    for id, win in pairs(wins) do
      if reopen or not desired[id] then
        if panels[id].close then
          panels[id].close(win, ctx)
        else
          api.nvim_win_close(win, false)
        end
        wins[id] = nil
      end
    end
    local target = M.editor(ctx.tab, ctx.win)
    if target then api.nvim_set_current_win(target) end
    for _, panel in ipairs(config.panels) do
      if desired[panel.id] and available(state, panel.id) and not wins[panel.id] then
        panel.open(ctx)
      end
    end
  end)
  state.wins = scan(ctx.tab)
  state.busy = false
  if not ok then vim.notify(tostring(err), vim.log.levels.ERROR, { title = "Sidebar" }) end
end

local function sync()
  local state, old = update_state()
  if not state.ctx or state.busy then return state end
  if old and (old.root ~= state.ctx.root or old.main ~= state.ctx.main or old.profile ~= state.ctx.profile) then
    local ids = actual_ids(state)
    if next(ids) then
      remember({ ctx = old, profile = state.override or old.profile, history = state.history }, ids)
      operate(state, selection(state), true)
    end
  end
  state.wins = scan(state.ctx.tab)
  return state
end

function M.toggle()
  local state = sync()
  if not state.ctx then return end
  local ids = actual_ids(state)
  if next(ids) then
    remember(state, ids)
    operate(state, {})
  else
    operate(state, selection(state))
  end
end

function M.toggle_panel(id)
  local state = sync()
  if not state.ctx or not available(state, id) then
    vim.notify("Panel unavailable in this project: " .. id, vim.log.levels.INFO)
    return
  end
  local ids = actual_ids(state)
  remember(state, vim.deepcopy(ids))
  ids[id] = not ids[id] or nil
  remember(state, ids)
  operate(state, ids)
end

local function focus_explorer(reveal)
  local state = sync()
  if not state.ctx or not available(state, "explorer") then return end
  local ids = actual_ids(state)
  ids.explorer = true
  operate(state, ids)
  remember(state, ids)
  if reveal then
    vim.cmd("Neotree reveal left")
  elseif state.wins.explorer then
    api.nvim_set_current_win(state.wins.explorer)
  end
end

function M.protected_filetypes()
  local result = { "terminal", "Trouble", "qf", "edgy" }
  for _, panel in ipairs(config.panels) do
    if panel.id ~= "explorer" then result[#result + 1] = panel.ft end
  end
  return result
end

function M.layout()
  local views = {}
  for _, panel in ipairs(config.panels) do
    views[#views + 1] = {
      ft = panel.ft, title = panel.title, filter = function(_, win) return matches(panel, win) end,
      size = { height = panel.height }, wo = panel.wo,
    }
  end
  return {
    left = views,
    options = { left = { size = function() return math.min(config.width, math.floor(vim.o.columns * 0.45)) end } },
    animate = { enabled = false },
    keys = { ["Q"] = M.toggle, ["<c-q>"] = false },
  }
end

local function command(args)
  local state = sync()
  if not state.ctx then return end
  local action, value = unpack(args.fargs)
  local tab = state.ctx.tab
  if action == "profile" then
    local function apply(profile)
      if not profile or api.nvim_get_current_tabpage() ~= tab then return end
      if profile ~= "auto" and not config.profiles[profile] then
        vim.notify("Unknown sidebar profile: " .. profile, vim.log.levels.WARN)
        return
      end
      state.override = profile ~= "auto" and profile or nil
      state.profile = state.override or state.ctx.profile
      if next(actual_ids(state)) then
        operate(state, selection(state))
      end
    end
    if value then return apply(value) end
    local choices = vim.tbl_keys(config.profiles)
    table.sort(choices)
    table.insert(choices, 1, "auto")
    vim.ui.select(choices, { prompt = "Sidebar profile" }, apply)
  elseif action == "panel" then
    if value then return M.toggle_panel(value) end
    local choices = vim.tbl_filter(function(id) return available(state, id) end, config.profiles[state.profile] or {})
    local open = actual_ids(state)
    vim.ui.select(choices, {
      prompt = "Sidebar panel",
      format_item = function(id) return (open[id] and "✓ " or "  ") .. panels[id].title end,
    }, function(id)
      if id and api.nvim_get_current_tabpage() == tab then M.toggle_panel(id) end
    end)
  else
    M.toggle()
  end
end

function M.setup()
  local group = api.nvim_create_augroup("ProjectSidebar", { clear = true })
  local scheduled = false
  api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TabEnter", "DirChanged" }, {
    group = group,
    callback = function()
      if scheduled then return end
      scheduled = true
      vim.schedule(function()
        scheduled = false
        if vim.v.exiting == vim.NIL then sync() end
      end)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      local win = tonumber(args.match)
      for _, state in pairs(tabs) do
        if not state.busy then
          for id, tracked in pairs(state.wins) do
            if win == tracked then
              local previous = {}
              for other in pairs(state.wins) do previous[other] = true end
              state.wins[id] = nil
              previous[id] = next(state.wins) == nil and true or nil
              remember(state, previous)
              break
            end
          end
        end
      end
    end,
  })
  api.nvim_create_autocmd("TabClosed", {
    group = group,
    callback = function()
      for tab in pairs(tabs) do
        if not api.nvim_tabpage_is_valid(tab) then tabs[tab] = nil end
      end
    end,
  })
  api.nvim_create_user_command("Sidebar", command, {
    nargs = "*",
    complete = function(_, line)
      if line:match("^Sidebar%s+profile%s") then
        return vim.list_extend({ "auto" }, vim.tbl_keys(config.profiles))
      elseif line:match("^Sidebar%s+panel%s") then
        return vim.tbl_keys(panels)
      end
      return { "panel", "profile" }
    end,
  })
  vim.keymap.set("n", "<leader>e", M.toggle, { desc = "Toggle project sidebar" })
  vim.keymap.set("n", "<leader>fe", function() M.toggle_panel("explorer") end, { desc = "Toggle file tree" })
  vim.keymap.set("n", "<leader>ft", function() M.toggle_panel("latex_toc") end, { desc = "Toggle LaTeX TOC" })
  vim.keymap.set("n", "<leader>o", function() focus_explorer(false) end, { desc = "Focus file tree" })
  vim.keymap.set("n", "<leader>ff", function() focus_explorer(true) end, { desc = "Reveal current file" })
end

return M
