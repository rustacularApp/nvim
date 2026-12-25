return {
  "jake-stewart/multicursor.nvim",
  branch = "1.0",
  config = function()
    local mc = require("multicursor-nvim")
    mc.setup()

    local set = vim.keymap.set

    -- Add or skip cursor above/below the main cursor
    set({ "n", "x" }, "<up>", function() mc.lineAddCursor(-1) end)
    set({ "n", "x" }, "<down>", function() mc.lineAddCursor(1) end)
    set({ "n", "x" }, "<leader><up>", function() mc.lineSkipCursor(-1) end)
    set({ "n", "x" }, "<leader><down>", function() mc.lineSkipCursor(1) end)

    -- Add or skip cursor at matching word/selection
    -- (Uses Alt instead of <leader>s / <leader>S / <leader>m to avoid
    -- conflicting with your treesj and nvim-spectre bindings)
    set({ "n", "x" }, "<M-n>", function() mc.matchAddCursor(1) end)
    set({ "n", "x" }, "<M-s>", function() mc.matchSkipCursor(1) end)
    set({ "n", "x" }, "<M-N>", function() mc.matchAddCursor(-1) end)
    set({ "n", "x" }, "<M-S>", function() mc.matchSkipCursor(-1) end)

    -- Add/remove cursors wherever you Ctrl + Left-Click
    set("n", "<c-leftmouse>", mc.handleMouse)
    set("n", "<c-leftdrag>", mc.handleMouseDrag)
    set("n", "<c-leftrelease>", mc.handleMouseRelease)

    -- Toggle cursors on/off (or add cursor at main position when disabled)
    set({ "n", "x" }, "<c-q>", mc.toggleCursor)

    -- Keymaps active only when multiple cursors exist
    mc.addKeymapLayer(function(layerSet)
      layerSet({ "n", "x" }, "<left>", mc.prevCursor)
      layerSet({ "n", "x" }, "<right>", mc.nextCursor)
      layerSet({ "n", "x" }, "<leader>x", mc.deleteCursor)
      layerSet("n", "<esc>", function()
        if not mc.cursorsEnabled() then
          mc.enableCursors()
        else
          mc.clearCursors()
        end
      end)
    end)

    -- Highlight cursors
    local hl = vim.api.nvim_set_hl
    hl(0, "MultiCursorCursor", { reverse = true })
    hl(0, "MultiCursorVisual", { link = "Visual" })
  end,
}
