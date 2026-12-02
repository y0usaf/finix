local RELAY = tern.getenv("TERN_LUA_RELAY_BIN") or (tern.plugin.dir .. "/bin/tern-lua-bridge")
local relay_proc = nil
local unloading = false
local session_globals = {}
local lua_queue = {}
local lua_running = false

local function send_relay(obj)
	if relay_proc then
		pcall(function() relay_proc:write(tern.json.encode(obj) .. "\n") end)
	end
end

local function serialize_val(v, depth)
	depth = depth or 0
	if depth > 4 then return "..." end
	local t = type(v)
	if t == "nil" then return "nil" end
	if t == "boolean" or t == "number" then return tostring(v) end
	if t == "string" then return v end
	if t == "table" then
		local ok, enc = pcall(tern.json.encode, v)
		if ok then return enc end
		local parts = {}
		for k, val in pairs(v) do
			table.insert(parts, tostring(k) .. "=" .. serialize_val(val, depth + 1))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(v)
end

local function build_outline(cx)
	local lines = {}
	local ok_s, cur = pcall(function() return cx.sessions:current() end)
	local focused = nil
	pcall(function() focused = cx.session:focused() end)
	if ok_s and cur then
		table.insert(lines, "Session: " .. tostring(cur.name or cur.id or "default"))
	end
	local tabs, panes = {}, {}
	pcall(function() tabs = cx.session:tabs() or {} end)
	pcall(function() panes = cx.session:panes() or {} end)
	local by_tab = {}
	for _, p in ipairs(panes) do
		if not p.parked then
			local tid = p.tab or 0
			by_tab[tid] = by_tab[tid] or {}
			table.insert(by_tab[tid], p)
		end
	end
	for idx, tab in ipairs(tabs) do
		local tid = tab.tab or tab.id or idx
		table.insert(lines, string.format("Tab %d [%s] %s", idx, tostring(tid), tostring(tab.title or tab.name or "")))
		for _, p in ipairs(by_tab[tid] or {}) do
			local mark = (focused and p.pane == focused) and "*" or " "
			local cwd = p.cwd and (" cwd=" .. tostring(p.cwd)) or ""
			table.insert(lines, string.format(" %s[%s] %s %s%s", mark, tostring(p.pane), tostring(p.kind or "pane"), tostring(p.title or p.program or ""), cwd))
		end
	end
	return table.concat(lines, "\n")
end

local pump_lua = nil
pump_lua = function()
	if lua_running or #lua_queue == 0 then return end
	lua_running = true
	local item = table.remove(lua_queue, 1)
	local sid = tostring(item.session_id or "default")
	session_globals[sid] = session_globals[sid] or {}
	local store = session_globals[sid]

	local logs, images = {}, {}
	local settled = false
	local function finish(ok, text)
		if settled then return end
		settled = true
		send_relay({ v = 1, id = item.id, ok = ok, text = text, images = images })
		lua_running = false
		pump_lua()
	end

	local fn = nil
	if item.kind == "cx_call" then
		fn = function()
			local ns_name = tostring(item.ns or "")
			local method_name = tostring(item.method or "")
			local ns_obj = cx[ns_name]
			if ns_obj == nil then error("unknown cx namespace: " .. ns_name, 2) end
			local m = ns_obj[method_name]
			if type(m) ~= "function" then error("unknown cx method: " .. ns_name .. "." .. method_name, 2) end
			local call_args = type(item.args) == "table" and item.args or {}
			local res = m(ns_obj, table.unpack(call_args))
			return await(res)
		end
	else
		local src = tostring(item.code or "")
		local cerr = nil
		fn, cerr = loadstring("return " .. src, "=tern_lua")
		if not fn then
			fn, cerr = loadstring(src, "=tern_lua")
		end
		if not fn then
			finish(false, "syntax error: " .. tostring(cerr))
			return
		end
	end

	local timeout_ms = math.min(120000, math.max(500, tonumber(item.timeout_ms) or 30000))
	tern.timer(timeout_ms, function()
		if not settled then finish(false, "tern lua timed out after " .. tostring(timeout_ms) .. "ms") end
	end)

	local cur_cx = item.cx
	local co
	local function await_one(x)
		if type(x) ~= "userdata" and type(x) ~= "table" then return x end
		local ok_m, nxt = pcall(function() return x.next end)
		if not ok_m or type(nxt) ~= "function" then return x end
		local done = false
		local sync_val, sync_err = nil, nil
		x:next(function(val, err, ncx)
			if settled then return end
			if ncx then cur_cx = ncx end
			if not done then
				done = true
				sync_val, sync_err = val, err
				if coroutine.status(co) == "suspended" then
					local rok, rerr = coroutine.resume(co, val, err)
					if not rok then finish(false, tostring(rerr)) end
				end
			end
		end)
		if done then
			if sync_err ~= nil then error(tostring(sync_err), 2) end
			return sync_val
		end
		local val, err = coroutine.yield()
		if err ~= nil then error(tostring(err), 2) end
		return val
	end

	local function await_all(list)
		local out = {}
		for i, x in ipairs(list) do out[i] = await_one(x) end
		return out
	end

	local env = setmetatable({
		tern = tern,
		args = item.args,
		await = await_one,
		await_all = await_all,
		see = function(p) if type(p) == "string" and p ~= "" then table.insert(images, p) end end,
		print = function(...)
			local parts = {}
			for i = 1, select("#", ...) do parts[i] = serialize_val(select(i, ...)) end
			table.insert(logs, table.concat(parts, "\t"))
		end,
	}, {
		__index = function(_, k)
			if k == "cx" then return cur_cx end
			if store[k] ~= nil then return store[k] end
			return _G[k]
		end,
		__newindex = function(_, k, v)
			store[k] = v
		end,
	})
	setfenv(fn, env)

	co = coroutine.create(function()
		local ok, res = pcall(fn)
		local out_str = table.concat(logs, "\n")
		if not ok then
			finish(false, (out_str ~= "" and (out_str .. "\n") or "") .. "error: " .. tostring(res))
			return
		end
		store._ = res
		store._out = out_str
		local text = ""
		if out_str ~= "" then text = out_str end
		if res ~= nil then
			local rs = serialize_val(res)
			text = text ~= "" and (text .. "\n" .. rs) or rs
		end
		finish(true, text ~= "" and text or "(ok)")
	end)
	local ok, err = coroutine.resume(co)
	if not ok then finish(false, tostring(err)) end
end

local function start_relay(cx)
	if relay_proc or unloading then return end
	local ok_k, wk = pcall(function() return cx:window_key() end)
	local wkey = (ok_k and wk and wk ~= "") and tostring(wk) or "main"
	local ok, child = pcall(function()
		return tern.process.spawn({ RELAY, wkey }, {
			split = "lines",
			stdout = function(line, fresh_cx)
				local pok, msg = pcall(tern.json.decode, line)
				if not pok or type(msg) ~= "table" then return end
				local active_cx = fresh_cx or cx
				if msg.type == "outline" then
					send_relay({ v = 1, id = msg.id, ok = true, text = build_outline(active_cx) })
				elseif msg.type == "reset" then
					session_globals[tostring(msg.session_id or "default")] = {}
					send_relay({ v = 1, id = msg.id, ok = true, text = "ok" })
				elseif msg.type == "lua" then
					table.insert(lua_queue, {
						kind = "lua",
						id = msg.id,
						session_id = msg.session_id,
						code = msg.code,
						args = msg.args,
						timeout_ms = msg.timeout_ms,
						cx = active_cx,
					})
					pump_lua()
				elseif msg.type == "cx_call" then
					table.insert(lua_queue, {
						kind = "cx_call",
						id = msg.id,
						session_id = msg.session_id,
						ns = msg.ns,
						method = msg.method,
						args = msg.args,
						timeout_ms = msg.timeout_ms,
						cx = active_cx,
					})
					pump_lua()
				end
			end,
			exit = function()
				relay_proc = nil
				if not unloading then
					tern.timer(1000, function() start_relay(cx) end)
				end
			end,
		})
	end)
	if ok then relay_proc = child end
end

tern.on("window_start", function(cx)
	start_relay(cx)
end)

tern.on("unload", function()
	unloading = true
	if relay_proc then
		pcall(function() relay_proc:kill("terminate") end)
		relay_proc = nil
	end
end)
