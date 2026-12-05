--!strict

local function leaves(tree: TabTree, out: { number }): { number }
	if tree.pane then
		table.insert(out, tree.pane)
		return out
	end
	for i = 1, 2 do
		local sub = tree[i]
		if sub then
			leaves(sub, out)
		end
	end
	return out
end

local function own_tab(cx: WindowCx, pane: number)
	local info = cx.session:pane(pane)
	if not info then
		return
	end
	if info.floating or info.parked then
		cx.layout:move_to_new_tab(pane, nil, { focus = info.focused })
		return
	end
	local tab = cx.session:tab_of(pane)
	local layout = tab and cx.session:layout(tab)
	if layout and layout.root.split then
		cx.layout:move_to_new_tab(pane, nil, { focus = info.focused })
	end
end

local function sweep(cx: WindowCx)
	local focused = cx.session:focused()
	for _, info in ipairs(cx.session:panes()) do
		if info.floating or info.parked then
			cx.layout:move_to_new_tab(info.pane, nil, { focus = info.pane == focused })
		end
	end
	for _, tab in ipairs(cx.session:tabs()) do
		local layout = cx.session:layout(tab.id)
		if layout and layout.root.split then
			local ids = leaves(layout.root, {})
			for i = 2, #ids do
				cx.layout:move_to_new_tab(ids[i], nil, { focus = ids[i] == focused })
			end
		end
	end
end

local function new_card(cx: WindowCx): boolean
	local focus = cx.session:focused()
	local info = focus and cx.session:pane(focus)
	local cwd = info and info.cwd ~= "" and info.cwd or nil
	cx.layout:new_tab({ cwd = cwd })
	return true
end

local function locked(): boolean
	return true
end

tern.override("split_right", new_card)
tern.override("split_down", new_card)

local locked_commands: { string } = {
	"next_layout",
	"layout:rail",
	"layout:float",
	"layout:tiles",
	"layout:studio",
	"layout:dock",
	"toggle_tab_orientation",
	"tabs:horizontal",
	"tabs:vertical",
	"toggle_sidebar",
	"toggle_widget_bar",
	"edit_widgets",
	"chat:reader",
	"chat:spine",
	"chat:console",
	"composer_text",
	"pane_headers:never",
	"pane_headers:split",
	"pane_headers:always",
	"equalize",
	"interface_style",
	"zoom",
	"next_pane",
	"previous_pane",
	"move_pane:left",
	"move_pane:right",
	"move_pane:up",
	"move_pane:down",
	"move_pane_to_tab",
	"open_url_in_split",
	"collapse_all_sessions",
	"native_surfaces",
	"fold_work",
	"fold_thinking",
	"surface_diffs",
	"surface_headings:auto",
	"surface_headings:annotated",
	"surface_headings:sized",
	"surface_md_colors:auto",
	"surface_md_colors:plain",
	"surface_md_colors:theme",
	"files",
	"focus_files",
	"reveal_active_file",
	"reveal_cwd",
	"files_pin",
	"open_folder",
	"files_filter",
	"files_collapse_all",
	"files_toggle_hidden",
	"pip",
	"pip_dock:left",
	"pip_dock:right",
	"pip_dock:up",
	"pip_dock:down",
	"pip_corner:top_left",
	"pip_corner:top_right",
	"pip_corner:bottom_left",
	"pip_corner:bottom_right",
	"pip_stash_all",
	"pip_over",
	"new_browser_pip",
	"open_url_in_pip",
	"peek",
	"mission_control",
	"park_pane",
	"parked_panes",
	"edit_draft",
	"review_changes",
	"new_window",
	"move_tab_to_window",
	"move_pane_to_window",
	"switch_host_window",
	"theme",
	"new_browser_block",
	"new_note",
	"reopen_note",
	"new_database",
	"new_memory_database",
	"open_database",
	"open_database_read_only",
	"open_recent_database",
	"new_notebook",
	"open_notebook",
	"new_board_block",
	"open_board",
	"open_as_board",
	"new_canvas_block",
	"open_canvas",
	"new_workplane",
	"new_task_manager_block",
	"profile_process",
	"new_screen_block",
	"release_screen",
	"screen_full_screen",
	"screen_grab",
	"new_git_block",
}

for _, cmd in ipairs(locked_commands) do
	tern.override(cmd, locked)
end

local locked_settings: { [string]: any } = @LOCKED_SETTINGS@

local function enforce_settings(cx: WindowCx)
	local patch: { [string]: any } = {}
	local dirty = false
	for k, v in pairs(locked_settings) do
		if cx.settings:get(k) ~= v then
			patch[k] = v
			dirty = true
		end
	end
	if dirty then
		cx.settings:set_many(patch)
	end
end

local PEEK_CSS = "html.lay-dock.tabs-v:not(.tabs-auto) body #sidebar { width: 170px; border-radius: 18px; }\n"
	.. "html.lay-dock.tabs-v:not(.tabs-auto) body #sidebar .tn-vt .nav-row .lbl { opacity: 1; pointer-events: auto; }"
local PEEK_DELAY_MS = 40
local PEEK_MS = 1400
local last_tab: number? = nil
local peek_seq = 0
local peek_open = false

tern.css("capsule-peek", "")

local function peek_capsule()
	peek_seq += 1
	local seq = peek_seq
	local close_after = PEEK_MS
	if not peek_open then
		close_after = PEEK_DELAY_MS + PEEK_MS
		tern.timer(PEEK_DELAY_MS, function()
			if peek_seq == seq and not peek_open then
				peek_open = true
				tern.css("capsule-peek", PEEK_CSS)
			end
		end)
	end
	tern.timer(close_after, function()
		if peek_seq == seq and peek_open then
			peek_open = false
			tern.css("capsule-peek", "")
		end
	end)
end

tern.on("window_start", function(cx: WindowCx)
	enforce_settings(cx)
	sweep(cx)
	local focused = cx.session:focused()
	last_tab = focused and cx.session:tab_of(focused) or nil
end)
tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	enforce_settings(cx)
	sweep(cx)
	if last_tab ~= nil and ev.tab ~= last_tab then
		peek_capsule()
	end
	last_tab = ev.tab
end)
tern.on("unload", function()
	peek_seq += 1
	peek_open = false
	tern.css("capsule-peek", "")
end)

tern.on("pane_created", function(ev: PaneEvent, cx: WindowCx)
	own_tab(cx, ev.pane)
	tern.timer(80, function(fresh: WindowCx?)
		if fresh then
			own_tab(fresh, ev.pane)
		end
	end)
end)
tern.on("float_moved", function(ev: any, cx: WindowCx)
	own_tab(cx, ev.pane)
end)

local binds: { { string } } = {
	{ "ctrl+p>n", "new_tab" },
	{ "ctrl+p>r", "new_tab" },
	{ "ctrl+p>d", "new_tab" },
	{ "ctrl+p>x", "close_pane" },
	{ "ctrl+p>tab", "next_tab_across_sessions" },
	{ "ctrl+p>shift+tab", "previous_tab_across_sessions" },
	{ "ctrl+p>j", "next_tab" },
	{ "ctrl+p>k", "previous_tab" },
	{ "ctrl+p>a", "inbox" },
	{ "ctrl+p>b", "inbox" },
	{ "ctrl+p>p", "find_pane" },
	{ "ctrl+p>g", "find_pane" },
	{ "ctrl+shift+u", "find_pane" },
	{ "alt+tab", "find_pane" },
}

for _, bind in ipairs(binds) do
	tern.bind(bind[1], bind[2])
end
