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
	if not info or info.floating or info.parked then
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
	"toggle_tab_orientation",
	"tabs:horizontal",
	"toggle_sidebar",
	"toggle_widget_bar",
	"edit_widgets",
	"chat:spine",
	"chat:console",
	"pane_headers:split",
	"pane_headers:always",
	"equalize",
	"interface_style",
}

for _, cmd in ipairs(locked_commands) do
	tern.override(cmd, locked)
end

local locked_settings: { [string]: any } = {
	layout = "Dock",
	tabs = "Vertical",
	tabs_autohide = false,
	pane_headers = "Never",
	widgets_hidden = true,
	surface_chat = "Reader",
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
	if dirty then
		cx.settings:set_many(patch)
	end
end

tern.on("window_start", function(cx: WindowCx)
	enforce_settings(cx)
	sweep(cx)
end)
tern.on("focus", function(_ev: FocusEvent, cx: WindowCx)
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

local binds: { { string } } = {
	{ "ctrl+p>n", "new_tab" },
	{ "ctrl+p>r", "new_tab" },
	{ "ctrl+p>d", "new_tab" },
	{ "ctrl+p>x", "close_pane" },
	{ "ctrl+p>tab", "next_tab_across_sessions" },
	{ "ctrl+p>shift+tab", "previous_tab_across_sessions" },
	{ "ctrl+p>h", "focus_pane:left" },
	{ "ctrl+p>j", "next_tab" },
	{ "ctrl+p>k", "previous_tab" },
	{ "ctrl+p>l", "focus_pane:right" },
	{ "ctrl+p>m", "park_pane" },
	{ "ctrl+p>s", "parked_panes" },
	{ "ctrl+p>t", "pip" },
	{ "ctrl+p>a", "inbox" },
	{ "ctrl+p>b", "inbox" },
	{ "ctrl+p>c", "peek" },
	{ "ctrl+p>p", "find_pane" },
	{ "ctrl+p>g", "find_pane" },
	{ "ctrl+shift+u", "find_pane" },
	{ "alt+tab", "find_pane" },
}

for _, bind in ipairs(binds) do
	tern.bind(bind[1], bind[2])
end
