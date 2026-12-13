-- The plain report and the optional interactive view share one row model.
-- Window state lives in this invocation's closures and dies with the scratch buffer.
local api = vim.api
local core = require("scope.core")
local picker = require("scope.picker")
local M = {}

function M.print()
    local rows, groups = picker.rows()
    local tabs = api.nvim_list_tabpages()
    local cached = 0
    for _, tab in ipairs(tabs) do
        if core.cache[tab] then
            cached = cached + 1
        end
    end
    local lines = {
        cached == 0 and "Scope cache: empty" or ("Scope cache: present for %d of %d tabs"):format(cached, #tabs),
        "+ modified   = shared   h hidden   :ScopeList! to navigate",
    }
    local i = 1
    for number, tab in ipairs(tabs) do
        local count = #groups[tab]
        local current = tab == api.nvim_get_current_tabpage() and " (current)" or ""
        local status = core.cache[tab] and "" or " (not cached)"
        table.insert(
            lines,
            ("Tab %d%s%s - %d buffer%s"):format(number, current, status, count, count == 1 and "" or "s")
        )
        if count == 0 then
            table.insert(lines, "  No scoped buffers")
        end
        while rows[i] and rows[i].tab == tab do
            local row = rows[i]
            table.insert(lines, ("  [%d] %s %s"):format(row.buf, row.flags, row.name))
            i = i + 1
        end
    end
    core.revalidate()
    api.nvim_echo({ { table.concat(lines, "\n") } }, true, {})
end

-- Keep the filename and nearest parent directories. Slice characters, never
-- UTF-8 bytes, and account for wide characters in the available screen cells.
local function fit(text, width)
    if vim.fn.strdisplaywidth(text) <= width then
        return text
    end
    local suffix = vim.fn.strcharpart(text, math.max(0, vim.fn.strchars(text) - width + 1))
    while suffix ~= "" and vim.fn.strdisplaywidth(suffix) >= width do
        suffix = vim.fn.strcharpart(suffix, 1)
    end
    return "…" .. suffix
end

local help = {
    "j/k    Navigate",
    "Enter  Visit owner",
    "m      Move to tab",
    "c      Copy to tab",
    "r      Refresh",
    "Esc    Back",
    "q      Close",
    "+      Modified",
    "=      Shared",
    "h      Hidden here",
}

function M.open()
    local source = api.nvim_get_current_tabpage()
    local current = api.nvim_get_current_buf()
    local scratch = api.nvim_create_buf(false, true)
    vim.bo[scratch].bufhidden = "wipe"
    local width = math.max(1, math.min(100, vim.o.columns - 4))
    local height = math.max(1, math.min(20, vim.o.lines - 5))
    local win = api.nvim_open_win(scratch, true, {
        relative = "editor",
        width = width,
        height = height,
        col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
        row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
        style = "minimal",
        border = "rounded",
    })
    vim.wo[win].cursorline = true
    vim.wo[win].wrap = false
    local rows, action, selected, page, valid
    local function render(mode)
        page = mode
        local lines, cursor = {}, 1
        local title = width >= 26 and " Scope   ? help   q quit " or " Scope "
        if page == "help" then
            title = " Keys "
            lines = help
        elseif page == "target" then
            title = " " .. action .. " to… "
            rows = {}
            for n, tab in ipairs(api.nvim_list_tabpages()) do
                if tab ~= selected.tab then
                    table.insert(rows, { tab = tab })
                    local buf = api.nvim_win_get_buf(api.nvim_tabpage_get_win(tab))
                    local name = api.nvim_buf_get_name(buf)
                    local prefix = ("Tab %d  "):format(n)
                    table.insert(
                        lines,
                        prefix .. fit(name == "" and "[No Name]" or vim.fn.strtrans(name), width - #prefix)
                    )
                end
            end
        else
            rows, valid = picker.rows(), core.guard()
            for i, row in ipairs(rows) do
                local prefix = ("%s%d %s [%d] "):format(
                    row.tab == source and "*" or " ",
                    row.number,
                    row.flags,
                    row.buf
                )
                lines[i] = prefix .. fit(row.name, width - #prefix)
                if row.tab == source and row.buf == current then
                    cursor = i
                end
            end
        end
        if #lines == 0 then
            lines[1] = page == "target" and "No other tabs" or "No scoped buffers"
        end
        local size = math.min(height, #lines)
        api.nvim_win_set_config(win, {
            relative = "editor",
            row = math.max(0, math.floor((vim.o.lines - size - 2) / 2)),
            col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
            height = size,
            title = title,
        })
        vim.bo[scratch].modifiable = true
        api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
        vim.bo[scratch].modifiable = false
        api.nvim_win_set_cursor(win, { cursor, 0 })
    end
    local function close()
        api.nvim_win_close(win, false)
    end
    local function map(key, callback, desc)
        vim.keymap.set("n", key, callback, { buffer = scratch, nowait = true, desc = desc })
    end
    local function row_at_cursor()
        return rows[api.nvim_win_get_cursor(win)[1]]
    end
    map("q", close, "Close Scope")
    map("<Esc>", function()
        if page then
            render()
        else
            close()
        end
    end, "Back or close")
    map("?", function()
        if page == "help" then
            render()
        else
            render("help")
        end
    end, "Toggle Scope help")
    map("r", function()
        render()
    end, "Refresh buffers")
    for key, label in pairs({ m = "Move", c = "Copy" }) do
        map(key, function()
            if not page and row_at_cursor() and valid() then
                action, selected = label, row_at_cursor()
                render("target")
            end
        end, label .. " to another tab")
    end
    map("<CR>", function()
        local row = row_at_cursor()
        if page == "help" or not row then
            return
        end
        close()
        if not valid() then
            vim.notify("Scope: tabs or session changed. Reopen the overview.", vim.log.levels.WARN)
            return
        end
        if not page then
            picker.visit(row.buf, row.tab)
        elseif picker.owns(selected.tab, selected.buf) then
            if action == "Copy" then
                core.add(selected.buf, row.tab)
            else
                -- Moving must replace each source split in its own tab context.
                local cache = core.cache
                api.nvim_set_current_tabpage(selected.tab)
                if
                    cache == core.cache
                    and api.nvim_get_current_tabpage() == selected.tab
                    and picker.owns(selected.tab, selected.buf)
                then
                    core.move_buf(selected.buf, row.tab)
                end
            end
        end
    end, "Visit buffer or confirm target")
    render()
end

return M
