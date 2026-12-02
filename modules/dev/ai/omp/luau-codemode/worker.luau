local luau = require("@lune/luau")
local stdio = require("@lune/stdio")
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local net = require("@lune/net")
local task = require("@lune/task")

local WIRE_V = 1
local hostSeq = 0
local toolSchemas = {}
local convStore = {}

local function writeFrame(obj)
	stdio.write(serde.encode("json", obj) .. "\n")
end

local function readFrame()
	local line = stdio.readLine()
	if not line or line == "" then return nil end
	line = line:gsub("\r?\n$", "")
	if line == "" then return nil end
	local ok, obj = pcall(serde.decode, "json", line)
	if not ok or type(obj) ~= "table" then return nil end
	return obj
end

local function hostCall(kind, payload)
	hostSeq += 1
	local id = "h" .. tostring(hostSeq)
	local req = { v = WIRE_V, type = "host_call", id = id, kind = kind }
	for k, v in pairs(payload) do
		req[k] = v
	end
	writeFrame(req)
	while true do
		local msg = readFrame()
		if not msg then
			error("host connection closed during " .. kind)
		end
		if msg.type == "host_res" and msg.id == id then
			return msg
		end
	end
end

local function serializeVal(v, depth)
	depth = depth or 0
	if depth > 4 then return "..." end
	local t = type(v)
	if t == "nil" then return "nil" end
	if t == "boolean" or t == "number" then return tostring(v) end
	if t == "string" then return v end
	if t == "table" then
		local ok, enc = pcall(serde.encode, "json", v)
		if ok then return enc end
		local parts = {}
		for k, val in pairs(v) do
			table.insert(parts, tostring(k) .. "=" .. serializeVal(val, depth + 1))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(v)
end

local TERN_HELP = {
	index = "Tern cx namespaces: cx.session, cx.layout, cx.canvas, cx.whiteboard, cx.settings, cx.actions, cx.procs, cx.sessions, cx.hosts, cx.board, cx.docs, cx.agents, cx.git, cx.screen, cx.notebook, cx.db, cx.browser",
	["cx.session"] = "cx.session: panes(), tabs(), focused(), resolve(spec), pane(id), read(pane, opts?), selection(pane?), surface(pane?), settle(pane, ms?)",
	["cx.layout"] = "cx.layout: new_tab(opts?), split(pane, dir?, opts?), focus(pane), move(pane, target, dir), resize(pane, delta), close(pane), float(pane, over?, corner?, opts?), dock(pane), park(pane), unpark(pane), arrange(spec)",
	["cx.agents"] = "cx.agents: list(), open(opts?), ask(pane, text), interrupt(pane), close(pane)",
	["cx.whiteboard"] = "cx.whiteboard: open(path?), read(pane), edit(pane, ops)",
}

local function buildHelp(topic)
	if not topic or topic == "" then
		local tnames = {}
		for name in pairs(toolSchemas) do table.insert(tnames, name) end
		table.sort(tnames)
		return table.concat({
			"Luau code-mode runtime:",
			"  sh(cmd, opts?) / exec(prog, args?, opts?) -> { ok, code, stdout, stderr }",
			"  fs: read, write, ls, stat, exists, isFile, isDir, mkdir, remove, copy, move",
			"  json/yaml/toml: encode(v), decode(s)",
			"  http: get(url, headers?), post(url, body?, headers?), request(opts)",
			"  see(path): attach PNG/JPEG/GIF/WebP image to result",
			"  tern(code) / tern.outline(): run Luau in Tern's live window.luau VM (all 17 cx.* namespaces + await)",
			"  tool.<name>(args): " .. (#tnames > 0 and table.concat(tnames, ", ") or "(none)"),
			"  help('tool.<name>') or help('tern') or help('cx.layout') for details; globals, _, _out persist across calls.",
		}, "\n")
	end
	if topic == "tern" then
		return TERN_HELP.index
	end
	if TERN_HELP[topic] then
		return TERN_HELP[topic]
	end
	local tname = topic:match("^tool%.(.+)$") or topic
	if toolSchemas[tname] then
		return serde.encode("json", toolSchemas[tname], true)
	end
	return "Unknown help topic: " .. tostring(topic)
end

local fsApi = {
	read = fs.readFile,
	write = fs.writeFile,
	ls = fs.readDir,
	stat = fs.metadata,
	isFile = fs.isFile,
	isDir = fs.isDir,
	exists = function(p) return fs.isFile(p) or fs.isDir(p) end,
	mkdir = fs.writeDir,
	remove = function(p)
		if fs.isDir(p) then fs.removeDir(p) else fs.removeFile(p) end
	end,
	copy = fs.copy,
	move = fs.move,
}

local jsonApi = {
	encode = function(v, pretty) return serde.encode("json", v, pretty == true) end,
	decode = function(s) return serde.decode("json", s) end,
}

local yamlApi = {
	encode = function(v) return serde.encode("yaml", v) end,
	decode = function(s) return serde.decode("yaml", s) end,
}

local tomlApi = {
	encode = function(v) return serde.encode("toml", v) end,
	decode = function(s) return serde.decode("toml", s) end,
}

local httpApi = {
	request = net.request,
	get = function(url, headers)
		return net.request({ url = url, method = "GET", headers = headers })
	end,
	post = function(url, body, headers)
		return net.request({ url = url, method = "POST", body = body, headers = headers })
	end,
}

local function shFn(cmd, opts)
	local res = process.exec("sh", { "-c", tostring(cmd) }, opts)
	return { ok = res.ok, code = res.code, stdout = res.stdout, stderr = res.stderr }
end

local function execFn(prog, args, opts)
	local res = process.exec(tostring(prog), args or {}, opts)
	return { ok = res.ok, code = res.code, stdout = res.stdout, stderr = res.stderr }
end

local function makeBase(activePrint, activeSee)
	local toolProxy = setmetatable({}, {
		__index = function(_, name)
			return function(args)
				local res = hostCall("tool", { name = tostring(name), args = args or {} })
				if type(res.images) == "table" then
					for _, p in ipairs(res.images) do activeSee(p) end
				end
				if not res.ok then
					error("tool." .. tostring(name) .. " failed: " .. tostring(res.text or res.error or "error"))
				end
				return res.text
			end
		end,
	})

	local ternProxy = setmetatable({
		outline = function()
			local res = hostCall("outline", {})
			if not res.ok then
				error("tern.outline failed: " .. tostring(res.text or res.error or "unavailable"))
			end
			return res.text
		end,
	}, {
		__call = function(_, code, timeoutMs)
			local res = hostCall("tern", { code = tostring(code or ""), timeout_ms = timeoutMs })
			if type(res.images) == "table" then
				for _, p in ipairs(res.images) do activeSee(p) end
			end
			if not res.ok then
				error("tern() failed: " .. tostring(res.text or res.error or "error"))
			end
			return res.text
		end,
	})

	return {
		print = activePrint,
		see = activeSee,
		help = buildHelp,
		sh = shFn,
		exec = execFn,
		fs = fsApi,
		json = jsonApi,
		yaml = yamlApi,
		toml = tomlApi,
		http = httpApi,
		task = task,
		cwd = process.cwd,
		env = process.env,
		tool = toolProxy,
		tern = ternProxy,
		pairs = pairs,
		ipairs = ipairs,
		tostring = tostring,
		tonumber = tonumber,
		type = type,
		typeof = typeof,
		pcall = pcall,
		xpcall = xpcall,
		error = error,
		assert = assert,
		select = select,
		next = next,
		unpack = unpack,
		setmetatable = setmetatable,
		getmetatable = getmetatable,
		rawget = rawget,
		rawset = rawset,
		rawequal = rawequal,
		string = string,
		table = table,
		math = math,
		bit32 = bit32,
		utf8 = utf8,
		os = os,
		coroutine = coroutine,
		buffer = buffer,
	}
end

local function evalCode(code)
	local logs = {}
	local images = {}
	local function activePrint(...)
		local parts = {}
		local n = select("#", ...)
		for i = 1, n do
			parts[i] = serializeVal(select(i, ...))
		end
		table.insert(logs, table.concat(parts, "\t"))
	end
	local function activeSee(path)
		if type(path) == "string" and path ~= "" then
			table.insert(images, path)
		end
	end

	local base = makeBase(activePrint, activeSee)
	local env = setmetatable({}, {
		__index = function(_, k)
			if k == "_G" then return convStore end
			local v = convStore[k]
			if v ~= nil then return v end
			return base[k]
		end,
		__newindex = function(_, k, v)
			convStore[k] = v
		end,
	})

	local okComp, bc = pcall(luau.compile, code)
	if not okComp then
		return false, nil, table.concat(logs, "\n"), images, tostring(bc)
	end
	local okLoad, fn = pcall(luau.load, bc, { debugName = "=lua", environment = env, injectGlobals = false })
	if not okLoad then
		return false, nil, table.concat(logs, "\n"), images, tostring(fn)
	end

	local okRun, res = pcall(fn)
	local outStr = table.concat(logs, "\n")
	if not okRun then
		return false, nil, outStr, images, tostring(res)
	end
	convStore._ = res
	convStore._out = outStr
	return true, res ~= nil and serializeVal(res) or nil, outStr, images, nil
end

writeFrame({ v = WIRE_V, type = "ready" })

while true do
	local msg = readFrame()
	if not msg then break end
	if msg.type == "init" then
		toolSchemas = {}
		if type(msg.tools) == "table" then
			for _, t in ipairs(msg.tools) do
				if type(t) == "table" and type(t.name) == "string" then
					toolSchemas[t.name] = t
				end
			end
		end
		writeFrame({ v = WIRE_V, type = "init_ok", count = (function() local c = 0 for _ in pairs(toolSchemas) do c += 1 end return c end)() })
	elseif msg.type == "reset" then
		table.clear(convStore)
		writeFrame({ v = WIRE_V, type = "reset_ok" })
	elseif msg.type == "eval" then
		local ok, val, outStr, imgs, err = evalCode(tostring(msg.code or ""))
		writeFrame({
			v = WIRE_V,
			type = "eval_res",
			id = msg.id,
			ok = ok,
			value = val,
			output = outStr,
			images = imgs,
			error = err,
		})
	end
end
