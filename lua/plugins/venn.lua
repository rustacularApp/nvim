return {
	"jbyuki/venn.nvim",
	keys = {
		{
			"<leader>vi",
			function()
				local venn_enabled = vim.b.venn_enabled
				if not venn_enabled then
					vim.b.venn_enabled = true

					-- Save current window-local options before overriding them
					vim.b.venn_prev_opts = {
						virtualedit = vim.wo.virtualedit,
						wrap = vim.wo.wrap,
						cursorline = vim.wo.cursorline,
						cursorcolumn = vim.wo.cursorcolumn,
					}

					-- Apply Venn-friendly options (local to this window)
					vim.wo.virtualedit = "all"
					vim.wo.wrap = false
					vim.wo.cursorline = true
					vim.wo.cursorcolumn = true

					-- Draw lines with HJKL
					vim.keymap.set("n", "J", "<C-v>j:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line down" })
					vim.keymap.set("n", "K", "<C-v>k:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line up" })
					vim.keymap.set("n", "L", "<C-v>l:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line right" })
					vim.keymap.set("n", "H", "<C-v>h:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line left" })
					-- Select a region in Visual Block mode (<C-v>) and press f to draw a box
					vim.keymap.set("v", "f", ":VBox<CR>", { buffer = 0, noremap = true, desc = "Venn draw box" })

					vim.notify("Venn drawing mode ON", vim.log.levels.INFO)
				else
					-- Restore your previous options (with safe fallbacks)
					local prev = vim.b.venn_prev_opts or {}
					vim.wo.virtualedit = prev.virtualedit ~= nil and prev.virtualedit or ""
					vim.wo.wrap = prev.wrap ~= nil and prev.wrap or true
					vim.wo.cursorline = prev.cursorline ~= nil and prev.cursorline or false
					vim.wo.cursorcolumn = prev.cursorcolumn ~= nil and prev.cursorcolumn or false
					vim.b.venn_prev_opts = nil

					vim.keymap.del("n", "J", { buffer = 0 })
					vim.keymap.del("n", "K", { buffer = 0 })
					vim.keymap.del("n", "L", { buffer = 0 })
					vim.keymap.del("n", "H", { buffer = 0 })
					vim.keymap.del("v", "f", { buffer = 0 })

					vim.b.venn_enabled = nil
					vim.notify("Venn drawing mode OFF", vim.log.levels.INFO)
				end
			end,
			desc = "Toggle Venn drawing mode",
		},
	},
}
