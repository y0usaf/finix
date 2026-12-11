--!strict

local CONFIG = (tern.getenv("XDG_CONFIG_HOME") or ((tern.getenv("HOME") or "") .. "/.config")) .. "/tern"
local CANDIDATES = {
	{ file = "/avatar.png", mime = "image/png" },
	{ file = "/avatar.svg", mime = "image/svg+xml" },
	{ file = "/avatar.webp", mime = "image/webp" },
	{ file = "/avatar.jpg", mime = "image/jpeg" },
}

local function load_avatar()
	for _, item in ipairs(CANDIDATES) do
		local path = CONFIG .. item.file
		if tern.fs.exists(path) then
			local ok, raw = pcall(tern.fs.read, path)
			if ok and type(raw) == "string" and #raw > 0 then
				tern.css("user-avatar", ':root:not(#carly) .sf-chat-reader { --user-avatar: url("data:' .. item.mime .. ";base64," .. tern.base64.encode(raw) .. '"); }')
				return
			end
		end
	end
end

load_avatar()
