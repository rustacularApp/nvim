local prev_opts = {}

return {
	"jbyuki/venn.nvim",
	keys = {
		{
			"<leader>vi",
			function()
				local win = vim.api.nvim_get_current_win()
				if not vim.b.venn_enabled then
					vim.b.venn_enabled = true

					-- Save previous window-local options in pure Lua
					prev_opts[win] = {
						virtualedit = vim.wo.virtualedit,
						wrap = vim.wo.wrap,
						cursorline = vim.wo.cursorline,
						cursorcolumn = vim.wo.cursorcolumn,
					}

					vim.wo.virtualedit = "all"
					vim.wo.wrap = false
					-- Comment these two out if your theme makes box lines look glitchy:
					vim.wo.cursorline = true
					vim.wo.cursorcolumn = true

					-- Left-click + drag selects a Visual Block (<C-v>) rectangle
					vim.keymap.set("n", "<LeftDrag>", "<LeftDrag><C-v>", opts)
					vim.keymap.set("x", "<LeftDrag>", function()
						if vim.fn.mode() ~= "\22" then -- "\22" is Visual Block (<C-v>)
							return "<LeftDrag><C-v>"
						end
						return "<LeftDrag>"
					end, { buffer = 0, noremap = true, silent = true, expr = true })

					-- Draw lines with HJKL
					vim.keymap.set("n", "J", "<C-v>j:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line down" })
					vim.keymap.set("n", "K", "<C-v>k:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line up" })
					vim.keymap.set("n", "L", "<C-v>l:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line right" })
					vim.keymap.set("n", "H", "<C-v>h:VBox<CR>", { buffer = 0, noremap = true, desc = "Venn line left" })
					-- Select a region in Visual Block mode (<C-v>) and press f to draw a box
					vim.keymap.set("v", "f", ":VBox<CR>", { buffer = 0, noremap = true, desc = "Venn draw box" })

					vim.notify("Venn drawing mode ON", vim.log.levels.INFO)
				else
					local prev = prev_opts[win]
					if prev then
						vim.wo.virtualedit = prev.virtualedit
						vim.wo.wrap = prev.wrap
						vim.wo.cursorline = prev.cursorline
						vim.wo.cursorcolumn = prev.cursorcolumn
						prev_opts[win] = nil
					else
						vim.wo.virtualedit = ""
						vim.wo.wrap = true
						vim.wo.cursorline = false
						vim.wo.cursorcolumn = false
					end

					pcall(vim.keymap.del, "n", "<LeftDrag>", { buffer = 0 })
					pcall(vim.keymap.del, "x", "<LeftDrag>", { buffer = 0 })
					pcall(vim.keymap.del, "n", "J", { buffer = 0 })
					pcall(vim.keymap.del, "n", "K", { buffer = 0 })
					pcall(vim.keymap.del, "n", "L", { buffer = 0 })
					pcall(vim.keymap.del, "n", "H", { buffer = 0 })
					pcall(vim.keymap.del, "v", "f", { buffer = 0 })

					vim.b.venn_enabled = nil
					vim.notify("Venn drawing mode OFF", vim.log.levels.INFO)
				end
			end,
			desc = "Toggle Venn drawing mode",
		},
	},
}
