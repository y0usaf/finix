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
}

for _, cmd in ipairs(locked_commands) do
	tern.override(cmd, locked)
end

local work_state = 0

local WORK_LABELS: { [number]: string } = {
	[0] = "Tools: Intent only",
	[1] = "Tools: Latest expanded",
	[2] = "Tools: All expanded",
}

local WORK_CSS: { [number]: string } = {
	[0] = [[
.sf-chat-reader.sf-main > .sf-work-now:not(.st-ask):not([data-role^='omp.ask']) > :is(.sf-tool-body, .sf-tool-more, .sf-card-body, .sf-more, .sf-section-body),
.sf-chat-reader.sf-main > .sf-work-now:not(.st-ask):not([data-role^='omp.ask']) :is(.sf-tool-body, .sf-tool-more, .sf-section[data-role^='omp.thinking'] > .sf-section-body),
.sf-chat-reader.sf-main > * > .sf-work-now:not(.st-ask):not([data-role^='omp.ask']) > :is(.sf-tool-body, .sf-tool-more, .sf-card-body, .sf-more, .sf-section-body),
.sf-chat-reader.sf-main > .sf-tool:not(.sf-work-open):not(.st-ask):not([data-role^='omp.ask']) > :is(.sf-tool-body, .sf-tool-more),
.sf-chat-reader.sf-main > .sf-card[data-role^='omp.tool']:not(.sf-work-open):not(.st-ask):not([data-role^='omp.ask']) > :is(.sf-card-body, .sf-more) {
	display: none;
}
]],
	[1] = "",
	[2] = [[
.sf-chat-reader.sf-main .sf-tool.collapsed.nopreview > .sf-tool-body:not(:empty),
.sf-chat-reader.sf-main .sf-card[data-role^='omp.tool'].collapsed.nopreview > .sf-card-body:not(:empty) {
	display: flex !important;
}
.sf-chat-reader.sf-main .sf-tool.clamped > .sf-tool-body,
.sf-chat-reader.sf-main .sf-card[data-role^='omp.tool'].clamped > .sf-card-body,
.sf-chat-reader.sf-main .sf-tool .sf-code.clamped > .sf-code-body,
.sf-chat-reader.sf-main .sf-tool .sf-shell.clamped .sf-shell-panes {
	max-height: none !important;
	overflow: visible !important;
	mask-image: none !important;
	-webkit-mask-image: none !important;
}
.sf-chat-reader.sf-main .sf-tool .sf-term-clip.clamped {
	height: auto !important;
	overflow: visible !important;
	mask-image: none !important;
	-webkit-mask-image: none !important;
}
.sf-chat-reader.sf-main .sf-tool.clamped > .sf-tool-more,
.sf-chat-reader.sf-main .sf-card[data-role^='omp.tool'].clamped > .sf-more,
.sf-chat-reader.sf-main .sf-tool .sf-code-more,
.sf-chat-reader.sf-main .sf-tool .sf-ansi-more {
	display: none !important;
}
]],
}

local locked_settings: { [string]: any } = {
	layout = "Dock",
	tabs = "Vertical",
	tabs_autohide = false,
	pane_headers = "Never",
	widgets_hidden = true,
	focus_enters_files = false,
	native_surfaces = true,
	surface_chat = "Reader",
	chat_width = "Standard",
	surface_md_colors = "Theme",
	surface_fold_thinking = true,
	surface_thought_lines = 1,
	agent_placement = "new_tab",
}

local function enforce_settings(cx: WindowCx)
	local patch: { [string]: any } = {}
	local dirty = false
	for k, v in pairs(locked_settings) do
		if cx.settings:get(k) ~= v then
			patch[k] = v
			dirty = true
		end
	end
	local fold_work = work_state ~= 2
	if cx.settings:get("surface_fold_work") ~= fold_work then
		patch.surface_fold_work = fold_work
		dirty = true
	end
	if dirty then
		cx.settings:set_many(patch)
	end
end

local function apply_work_state(cx: WindowCx, notify: boolean)
	tern.css("work_expand", WORK_CSS[work_state] or "")
	local fold_work = work_state ~= 2
	if cx.settings:get("surface_fold_work") ~= fold_work then
		cx.settings:set("surface_fold_work", fold_work)
	end
	if notify then
		cx:toast("info", WORK_LABELS[work_state] or "")
	end
end

tern.css("work_expand", WORK_CSS[work_state])

tern.command({
	id = "cycle_work_expand",
	title = "Cycle tool detail (Intent / Latest / All)",
	group = "Surface",
	run = function(cx: WindowCx)
		local pane = cx.session:focused()
		if not pane then
			work_state = (work_state + 1) % 3
			apply_work_state(cx, true)
			return
		end
		local info = cx.session:pane(pane)
		local is_surface = info ~= nil and info.kind == "agent"
		if not is_surface then
			local ok, surf = pcall(function()
				return cx.session:surface(pane, { nodes = 1, depth = 1 })
			end)
			if ok and type(surf) == "table" and surf.dock ~= nil then
				is_surface = true
			end
		end
		if is_surface then
			work_state = (work_state + 1) % 3
			apply_work_state(cx, true)
		elseif info ~= nil and info.kind == "terminal" then
			pcall(function()
				cx:run(pane, "\x0f")
			end)
		else
			work_state = (work_state + 1) % 3
			apply_work_state(cx, true)
		end
	end,
})

tern.on("window_start", function(cx: WindowCx)
	tern.css("work_expand", WORK_CSS[work_state] or "")
	enforce_settings(cx)
	sweep(cx)
end)
tern.on("focus", function(_ev: FocusEvent, cx: WindowCx)
	enforce_settings(cx)
	sweep(cx)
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
