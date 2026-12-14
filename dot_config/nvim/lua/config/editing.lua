-- 日常编辑增强与搜索快捷键。
-- <leader> 是空格；n = 普通模式，x = 可视选择模式，o = 等待动作的操作符模式。
-- 例如 <leader><leader>s 就是依次按 空格、空格、s；<cmd>...<cr> 表示执行命令并回车。

-- 启用包围符编辑并使用默认设置，例如给文本添加/替换/删除括号或引号。
require("nvim-surround").setup({})
-- 启用括号、引号等字符的自动配对。
require("nvim-autopairs").setup({ map_cr = false })
-- 回车仅在已用 Ctrl+n/Ctrl+p 选中候选时确认补全；否则照常换行，并保留括号内自动换行/缩进。
-- IntelliJ 的默认回车不调用 autopairs，因此统一在此处理，避免局部映射遮蔽。
vim.keymap.set("i", "<CR>", function()
  if vim.fn.pumvisible() ~= 0 and vim.fn.complete_info({ "selected" }).selected ~= -1 then
    return vim.api.nvim_replace_termcodes("<C-y>", true, false, true)
  end
  return require("nvim-autopairs").autopairs_cr()
end, { expr = true, replace_keycodes = false, desc = "Accept native completion or insert paired newline" })
-- Neovim 0.13 原生多光标。只映射普通和可视模式，插入模式仍用 Ctrl+n 选择补全。
-- 普通模式从整词开始，手动选区始终按字面量追加。离开选区就清除标记，
-- 内部重选时才恢复整词标记，避免匹配到完整单词后意外改变片段搜索规则。
local mark_word = "<Cmd>let b:ctrl_n_word = 1<CR>"
vim.api.nvim_create_autocmd("ModeChanged", {
  group = vim.api.nvim_create_augroup("UserSelectNext", { clear = true }),
  pattern = "v:*",
  callback = function(event)
    vim.b[event.buf].ctrl_n_word = nil
  end,
})
vim.keymap.set("n", "<C-n>", "viw" .. mark_word, { desc = "选中当前单词" })
vim.keymap.set("x", "<C-n>", function()
  -- 多行和块选区使用原生 Q，逐个匹配仅用于单行字符选区。
  if vim.fn.mode() ~= "v" or vim.fn.line("v") ~= vim.fn.line(".") then
    return "Q"
  end
  local text = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."))[1]
  if not text or text == "" then
    return "<Ignore>"
  end
  -- 整词匹配避免选中更长的变量名。手动选择的片段按字面量查找。
  local literal = vim.fn.escape(text, "\\")
  local whole = vim.b.ctrl_n_word and vim.fn.match(text, [[^\k\+$]]) == 0
  if whole then
    literal = [[\<]] .. literal .. [[\>]]
  end
  local row, col = unpack(vim.fn.searchpos([[\C\V]] .. literal, "nW"))
  if row == 0 then
    return "<Ignore>"
  end
  -- 在选区起点放置光标，主光标前进到下一处，再由原生多光标同步选择。
  local steps = vim.fn.strchars(text, true) - 1
  local motion = steps > 0 and steps .. "l" or ""
  local select_next = ("<Esc>`<1Q<Cmd>call cursor(%d,%d)<CR>v"):format(row, col) .. motion
  return select_next .. (whole and mark_word or "")
end, { expr = true, desc = "追加下一个匹配或为选区逐行添加光标" })
-- 启用 Flash 跳转，但关闭其 char 模式，保留 f/F/t/T 的原有字符查找行为。
require("flash").setup({ modes = { char = { enabled = false } } })
-- 文件和全文搜索包含隐藏配置文件，仍遵循 .gitignore，并排除 Git 内部数据。
-- 文件搜索的默认值已包含隐藏文件并排除 .git；全文搜索在默认 rg 参数上补充同样的规则。
require("fzf-lua").setup({
  -- 居中显示，宽屏左右分栏，窄屏将预览放在下方。
  winopts = {
    width = 0.88,
    height = 0.82,
    row = 0.5,
    col = 0.5,
    preview = { layout = "flex", horizontal = "right:52%", vertical = "down:45%", flip_columns = 110 },
  },
  fzf_opts = { ["--pointer"] = "❯", ["--marker"] = "●" },
  files = { winopts = { title = " 查找文件 " } },
  buffers = { winopts = { title = " 打开的文件 " } },
  grep = {
    winopts = { title = " 搜索文本 " },
    hidden = true,
    rg_opts = '--column --line-number --no-heading --color=always --smart-case --max-columns=4096 -g "!.git" -e',
  },
})
-- 代码操作等 vim.ui.select 选择菜单也使用 fzf-lua 浮窗。
require("fzf-lua").register_ui_select()

-- 从文件确定搜索范围，避免从主目录启动 nvim 后误搜整个主目录。
-- 优先使用整个 Git 仓库；无 Git 时采用最近的构建标记或文件所在目录。
local function search_root()
  local file = vim.api.nvim_buf_get_name(0)
  if vim.bo.buftype ~= "" or file == "" then
    return vim.fn.getcwd()
  end
  local config = vim.fs.normalize(vim.fn.stdpath("config"))
  if vim.startswith(vim.fs.normalize(file), config .. "/") then
    return config
  end
  return vim.fs.root(0, { ".git" })
    or vim.fs.root(
      0,
      { "pom.xml", "build.gradle", "build.gradle.kts", "package.json", "pyproject.toml", "Cargo.toml", "go.mod" }
    )
    or vim.fs.dirname(file)
end

-- 空格 f f：按文件名查找文件。
vim.keymap.set("n", "<leader>ff", function()
  require("fzf-lua").files({ cwd = search_root() })
end, { desc = "Find project files" })
-- 大写 F/G 保留按当前工作目录搜索的入口，便于临时跨项目查找。
vim.keymap.set("n", "<leader>fF", "<cmd>FzfLua files<cr>", { desc = "Find files in working directory" })
-- Git 标记仅在关联的文件中启用快捷键，不占用原生差异跳转键。
require("gitsigns").setup({
  preview_config = { border = "rounded" },
  on_attach = function(buf)
    local gs = require("gitsigns")
    vim.keymap.set("n", "<leader>hp", gs.preview_hunk, { buffer = buf, desc = "预览当前 Git 改动" })
    vim.keymap.set("n", "<leader>hb", gs.blame_line, { buffer = buf, desc = "查看当前行提交" })
  end,
})
-- 空格 a：在当前标签页开关逐行提交记录。关闭窗口时由 Gitsigns 恢复滚动和折叠。
vim.keymap.set("n", "<leader>a", function()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "gitsigns-blame" then
      vim.api.nvim_win_close(win, false)
      return
    end
  end
  if not vim.b.gitsigns_status_dict then
    vim.notify("当前文件暂无可用的 Git 记录。", vim.log.levels.INFO)
    return
  end
  require("gitsigns").blame()
end, { desc = "开关 Git 逐行提交记录" })
-- 空格 f g：按内容搜索项目文本，live_grep 通常调用外部 rg（ripgrep）。
vim.keymap.set("n", "<leader>fg", function()
  require("fzf-lua").live_grep({ cwd = search_root() })
end, { desc = "Search project text" })
vim.keymap.set("n", "<leader>fG", "<cmd>FzfLua live_grep<cr>", { desc = "Search text in working directory" })
vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<cr>", { desc = "Clear search highlight" })
-- 空格 f b：搜索已打开的 buffer。
vim.keymap.set("n", "<leader>fb", "<cmd>FzfLua buffers<cr>", { desc = "Find open buffers" })
-- 空格 f h：搜索 Neovim/插件帮助标签。
vim.keymap.set("n", "<leader>fh", "<cmd>FzfLua helptags<cr>", { desc = "Search help" })
-- 空格 空格 s：启动 Flash，输入搜索内容后按提示标签跳转；支持选择和操作符组合。
vim.keymap.set({ "n", "x", "o" }, "<leader><leader>s", function()
  require("flash").jump()
end, { desc = "Flash: search and jump" })

-- 复用的按行跳转函数：forward 为 true 向下，为 false 向上。
local function flash_line(forward)
  require("flash").jump({
    -- 使用搜索模式；max_length = 0 直接进入标签选择；不绕回文件开头/结尾，只处理当前窗口。
    search = { mode = "search", max_length = 0, forward = forward, wrap = false, multi_window = false },
    -- 把跳转标签放在匹配位置之后，偏移为 0 行、0 列。
    label = { after = { 0, 0 } },
    -- ^ 匹配行首，因此每个候选跳转目标对应一行。
    pattern = "^",
  })
end
-- 空格 空格 j：选择下方某一行并跳转。
vim.keymap.set({ "n", "x", "o" }, "<leader><leader>j", function()
  flash_line(true)
end, { desc = "Flash: line below" })
-- 空格 空格 k：选择上方某一行并跳转。
vim.keymap.set({ "n", "x", "o" }, "<leader><leader>k", function()
  flash_line(false)
end, { desc = "Flash: line above" })
