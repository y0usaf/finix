--!strict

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
	local focused = cx.session:focused()
	last_tab = focused and cx.session:tab_of(focused) or nil
end)
tern.on("focus", function(ev: FocusEvent)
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
