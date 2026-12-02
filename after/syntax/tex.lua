-- VimTeX 把 `\begin{env}[...]` 的可选参数统一当作普通参数（texEnvOpt）处理，这个
-- 语法区里不包含数学区，所以标题里的 `$...$` 不会被识别成 mathzone：
-- 标题里的行内公式既没有 VimTeX 的高亮/隐藏，也会让 UltiSnips 的 math() context
-- （vimtex#syntax#in_mathzone()）返回假，数学 snippet 在标题里不展开。
--
-- 笔记模板 CarlosTexNote.cls 用 \NewDocumentEnvironment 定义定理类环境，VimTeX
-- 只识别导言区里 \newtheorem 声明出来的定理环境。这里仿照
-- vimtex#syntax#core#init_post() 里 texTheoremEnvBgn 的写法，把这些环境名注册
-- 成定理环境，让可选参数改用 texTheoremEnvOpt（contains=TOP，允许数学区）。
-- 使用独立的 group 名，避免覆盖 VimTeX 自己对 \newtheorem 环境的规则。
local THEOREM_LIKE_ENVS = {
	"definition",
	"theorem",
	"property",
	"corollary",
	"lemma",
	"proposition",
	"example",
	"solution",
	"remark",
	"proof",
	"keybox",
	"warningbox",
	"methodbox",
	"summarybox",
	"recallbox",
}

local function register_theorem_like_env_titles()
	-- Only add this rule when VimTeX syntax is active.
	if vim.fn.exists("*vimtex#syntax#in_mathzone") ~= 1 then
		return
	end
	if vim.fn.hlexists("texTheoremEnvOpt") ~= 1 then
		return
	end

	local pattern = "\\%#=1\\\\begin{\\%("
		.. table.concat(THEOREM_LIKE_ENVS, "\\|")
		.. "\\)}"
	vim.cmd(
		('syntax match texNoteTheoremEnvBgn "%s" nextgroup=texTheoremEnvOpt skipwhite skipnl contains=texCmdEnv'):format(
			pattern
		)
	)
end

register_theorem_like_env_titles()
