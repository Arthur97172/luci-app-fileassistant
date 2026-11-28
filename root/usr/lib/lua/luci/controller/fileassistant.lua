-- luci-app-fileassistant - backend
--
-- File assistant API and installer API for the LuCI File Assistant page.
-- All routes live under admin/system/fileassistant/api/ and are call() leaves,
-- which are not covered by LuCI's automatic POST protection, so every route
-- validates its CSRF token manually against the dispatcher session token.

module("luci.controller.fileassistant", package.seeall)

local http = require "luci.http"
local fs = require "nixio.fs"
local util = require "luci.util"
local dispatcher = require "luci.dispatcher"

local APP_VERSION = "1.0.0"
local SETTINGS_FILE = "/etc/fileassistant.json"

local STATE_ROOT = "/tmp/fileassistant"
local SESS_ROOT = STATE_ROOT .. "/sess"
local INST_ROOT = STATE_ROOT .. "/inst"
local ZT_ROOT = STATE_ROOT .. "/zt"
local DL_ROOT = STATE_ROOT .. "/dl"
local INST_STATE = INST_ROOT .. "/state"

local MAX_UPLOAD = 8 * 1024 * 1024 * 1024
local MAX_INSTALL = 512 * 1024 * 1024
local MAX_EDIT = 96 * 1024
local MAX_LIST = 5000
local MAX_SEARCH = 500
local SEARCH_DEPTH = 12

local jsonc_ok, jsonc = pcall(require, "luci.jsonc")

-- ---------------------------------------------------------------------------
-- routes
-- ---------------------------------------------------------------------------

local API = { "admin", "system", "fileassistant", "api" }
local ROUTES = {
	"list", "stat", "download", "raw", "zipdl", "readfile", "writefile",
	"mkdir", "mkfile", "chmod", "copy", "move", "rename", "symlink",
	"info", "search", "dirsize", "trash_list", "trash_restore", "trash_delete",
	"trash_empty", "settings", "about", "capabilities",
	"disk_status", "disk_info",
	"ztask_start", "ztask_status", "ztask_cancel",
	"upload_start", "upload_chunk", "upload_status", "upload_finish", "upload_cancel",
	"install_start", "install_run", "install_fetch", "install_status",
	"install_log", "install_cancel", "install_clean"
}

function index()
	for _, name in ipairs(ROUTES) do
		local path = { API[1], API[2], API[3], API[4], name }
		entry(path, call("api_" .. name)).leaf = true
	end
end

-- ---------------------------------------------------------------------------
-- small helpers
-- ---------------------------------------------------------------------------

local function json_out(t)
	http.prepare_content("application/json")
	http.write_json(t or {})
end

local function fail(code, extra)
	local t = { error = code, code = code }
	if extra then
		for k, v in pairs(extra) do t[k] = v end
	end
	json_out(t)
end

local function ok(extra)
	local t = { ok = true }
	if extra then
		for k, v in pairs(extra) do t[k] = v end
	end
	json_out(t)
	return t
end

local function need_token()
	local supplied = http.formvalue("token")
	local expected = dispatcher.context and dispatcher.context.authtoken or ""
	if not supplied or supplied == "" or supplied ~= expected then
		fail("ERR_TOKEN")
		return false
	end
	return true
end

local function has_control(s)
	return string.find(s, "%c") ~= nil
end

-- Absolute path validation. Rejects control characters, backslashes and
-- "."/".." segments; collapses repeated slashes; returns nil if invalid.
function clean_path(p)
	if not p or p == "" then return "/" end
	if #p > 1024 then return nil end
	if has_control(p) or string.find(p, "\\", 1, true) then return nil end
	p = string.gsub(p, "/+", "/")
	if string.sub(p, 1, 1) ~= "/" then p = "/" .. p end
	for seg in string.gmatch(p, "[^/]+") do
		if seg == "." or seg == ".." then return nil end
	end
	if #p > 1 then p = string.gsub(p, "/+$", "") end
	return p
end

-- A single path component (file name): no separators, no ".", "..", no
-- control characters, bounded length.
function clean_name(n)
	if not n or n == "" or #n > 200 then return nil end
	if n == "." or n == ".." then return nil end
	if has_control(n) then return nil end
	if string.find(n, "/", 1, true) or string.find(n, "\\", 1, true) then return nil end
	return n
end

local function basename(p)
	return (string.match(p, "([^/]+)$")) or p
end

local function parent_of(p)
	local d = string.match(p, "^(.*)/[^/]*$")
	if not d or d == "" then return "/" end
	return d
end

local function is_dir(st)
	return st and (st.type == "dir" or st.mode == "directory" or st.mode == "dir")
end

local function is_dir_path(p)
	local st = fs.stat(p)
	return st and is_dir(st)
end

local function clean_mode(m)
	if not m or m == "" then return nil end
	if not string.match(m, "^[0-7][0-7][0-7][0-7]?$") then return nil end
	return m
end

local function shellquote(s)
	return util.shellquote(s)
end

-- Run a command, return true when its exit status is 0.
local function sh_ok(cmd)
	local h = io.popen("(" .. cmd .. ") >/dev/null 2>&1; echo $?")
	if not h then return false end
	local out = h:read("*a") or ""
	h:close()
	return (string.match(out, "%d+") == "0")
end

-- Run a command and capture stdout (stderr discarded).
local function capture(cmd)
	local h = io.popen(cmd .. " 2>/dev/null")
	if not h then return "" end
	local out = h:read("*a") or ""
	h:close()
	return out
end

local function command_exists(name)
	local h = io.popen("command -v " .. name .. " 2>/dev/null")
	if not h then return false end
	local out = h:read("*a") or ""
	h:close()
	return out ~= ""
end

local function fmt_size(n)
	n = tonumber(n) or 0
	if n < 1024 then return n .. " B" end
	if n < 1048576 then return string.format("%.1f KB", n / 1024) end
	if n < 1073741824 then return string.format("%.1f MB", n / 1048576) end
	return string.format("%.2f GB", n / 1073741824)
end

local function hexrand(nbytes)
	local rf = io.open("/dev/urandom", "rb")
	if rf then
		local b = rf:read(nbytes)
		rf:close()
		if b and #b == nbytes then
			return (string.gsub(b, ".", function(c)
				return string.format("%02x", string.byte(c))
			end))
		end
	end
	local parts = {}
	for i = 1, math.ceil(nbytes / 4) do
		parts[#parts + 1] = string.format("%08x", math.random(0xffffffff))
	end
	return string.sub(table.concat(parts), 1, nbytes * 2)
end

local function mkdir_p(p)
	if fs.access(p) then return true end
	local cur = ""
	for seg in string.gmatch(p, "[^/]+") do
		cur = cur .. "/" .. seg
		if not fs.access(cur) then pcall(fs.mkdir, cur) end
	end
	return fs.access(p) and true or false
end

-- Insert _N before the extension so archives and installers keep a working
-- suffix: report.pdf -> report_1.pdf
local function dedupe_name(dir, name)
	local target = dir .. "/" .. name
	if not fs.access(target) then return name end
	local base, ext = string.match(name, "^(.*)(%.[^%.]+)$")
	if not base then base, ext = name, "" end
	local i = 1
	while true do
		local candidate = base .. "_" .. i .. ext
		if not fs.access(dir .. "/" .. candidate) then return candidate end
		i = i + 1
	end
end

local function read_file(p, max)
	local f = io.open(p, "rb")
	if not f then return nil end
	local data = f:read(max or "*a")
	f:close()
	return data
end

local function write_file(p, data)
	local f = io.open(p, "wb")
	if not f then return false end
	local okw = f:write(data)
	f:close()
	return okw and true or false
end

local function prune_old()
	pcall(function()
		local now = os.time()
		local function sweep(dir, max_age)
			if not fs.access(dir) then return end
			local okd, iter, obj = pcall(fs.dir, dir)
			if not okd then return end
			for f in iter, obj do
				if f ~= "." and f ~= ".." then
					local fp = dir .. "/" .. f
					local st = fs.lstat(fp)
					if st and (now - (st.mtime or 0)) > max_age then
						if st.type == "dir" then
							sh_ok("rm -rf " .. shellquote(fp))
						else
							pcall(fs.unlink, fp)
						end
					end
				end
			end
		end
		sweep(SESS_ROOT, 7200)
		sweep(DL_ROOT, 3600)
		local cur = current_install_dir()
		if fs.access(INST_ROOT) then
			local okd, iter, obj = pcall(fs.dir, INST_ROOT)
			if okd then
				for f in iter, obj do
					if f ~= "." and f ~= ".." and f ~= "state" then
						local fp = INST_ROOT .. "/" .. f
						local st = fs.lstat(fp)
						if st and st.type == "dir" and fp ~= cur and (now - (st.mtime or 0)) > 21600 then
							sh_ok("rm -rf " .. shellquote(fp))
						end
					end
				end
			end
		end
	end)
end

-- ---------------------------------------------------------------------------
-- settings
-- ---------------------------------------------------------------------------

local SETTINGS_DEFAULTS = {
	home = "/",
	showHidden = false,
	jump = true,
	view = "list",
	sortBy = "name",
	sortDesc = false
}

local function parse_settings_raw(raw)
	local t = {}
	if jsonc_ok and raw and raw ~= "" then
		local pok, parsed = pcall(jsonc.parse, raw)
		if pok and type(parsed) == "table" then return parsed end
	end
	if raw then
		local home = string.match(raw, '"home"%s*:%s*"([^"]*)"')
		if home then t.home = home end
		local view = string.match(raw, '"view"%s*:%s*"([^"]*)"')
		if view then t.view = view end
		local sortBy = string.match(raw, '"sortBy"%s*:%s*"([^"]*)"')
		if sortBy then t.sortBy = sortBy end
		t.showHidden = string.match(raw, '"showHidden"%s*:%s*true') ~= nil
		t.jump = string.match(raw, '"jump"%s*:%s*true') ~= nil
		t.sortDesc = string.match(raw, '"sortDesc"%s*:%s*true') ~= nil
	end
	return t
end

local function load_settings()
	local t = {}
	for k, v in pairs(SETTINGS_DEFAULTS) do t[k] = v end
	local raw = read_file(SETTINGS_FILE, 65536)
	if raw and raw ~= "" then
		local parsed = parse_settings_raw(raw)
		for k, v in pairs(parsed) do t[k] = v end
	end
	if not t.home or not fs.access(t.home) or not is_dir_path(t.home) then
		t.home = "/"
	end
	if t.view ~= "list" and t.view ~= "grid" then t.view = "list" end
	if t.sortBy ~= "name" and t.sortBy ~= "size" and t.sortBy ~= "mtime" then t.sortBy = "name" end
	t.showHidden = t.showHidden and true or false
	t.jump = t.jump and true or false
	t.sortDesc = t.sortDesc and true or false
	return t
end

local function save_settings(t)
	local data
	if jsonc_ok then
		local pok, encoded = pcall(jsonc.stringify, t)
		if pok and encoded then data = encoded end
	end
	if not data then
		local function jstr(s)
			s = string.gsub(tostring(s), "\\", "\\\\")
			s = string.gsub(s, '"', '\\"')
			return '"' .. s .. '"'
		end
		data = "{"
			.. '"home":' .. jstr(t.home)
			.. ',"showHidden":' .. (t.showHidden and "true" or "false")
			.. ',"jump":' .. (t.jump and "true" or "false")
			.. ',"view":' .. jstr(t.view)
			.. ',"sortBy":' .. jstr(t.sortBy)
			.. ',"sortDesc":' .. (t.sortDesc and "true" or "false")
			.. "}"
	end
	return write_file(SETTINGS_FILE, data)
end

function api_settings()
	local method = http.getenv("REQUEST_METHOD")
	if method == "POST" then
		if not need_token() then return end
		local body = http.content() or ""
		local inp
		if jsonc_ok and body ~= "" then
			local pok, parsed = pcall(jsonc.parse, body)
			if pok and type(parsed) == "table" then inp = parsed end
		end
		if not inp then fail("ERR_DATA") return end

		local out = load_settings()
		if inp.home ~= nil then
			local h = clean_path(inp.home)
			if h and fs.access(h) and is_dir_path(h) then
				out.home = h
			else
				fail("ERR_NOT_DIR")
				return
			end
		end
		if type(inp.showHidden) == "boolean" then out.showHidden = inp.showHidden end
		if type(inp.jump) == "boolean" then out.jump = inp.jump end
		if type(inp.sortDesc) == "boolean" then out.sortDesc = inp.sortDesc end
		if type(inp.view) == "string" and (inp.view == "list" or inp.view == "grid") then out.view = inp.view end
		if type(inp.sortBy) == "string" and string.match(inp.sortBy, "^[%w-]+$") and #inp.sortBy <= 16 then
			out.sortBy = inp.sortBy
		end
		if not save_settings(out) then fail("ERR_WRITE") return end
		ok({ settings = out })
	else
		json_out({ settings = load_settings() })
	end
end

-- ---------------------------------------------------------------------------
-- listing / stat / search
-- ---------------------------------------------------------------------------

local function icon_for(name)
	local ext = string.lower(string.match(name, "%.([^%.]+)$") or "")
	if string.match(ext, "png|jpg|jpeg|gif|webp|svg|bmp|ico|heic|avif") then return "image" end
	if string.match(ext, "mp4|mkv|avi|mov|flv|wmv|ts|webm|m4v|mpg|mpeg") then return "video" end
	if string.match(ext, "mp3|wav|flac|aac|ogg|m4a|opus|ape|wma") then return "audio" end
	if string.match(ext, "zip|rar|7z|tar|gz|bz2|xz|tgz|txz|zst") then return "archive" end
	if string.match(ext, "txt|log|md|conf|cfg|ini|sh|py|lua|js|json|html|htm|css|xml|yaml|yml|uci") then return "text" end
	if ext == "pdf" then return "pdf" end
	if string.match(ext, "ipk|apk") then return "package" end
	return "file"
end

local function list_dir(p)
	local entries = {}
	local truncated = false
	local okd, iter, obj = pcall(fs.dir, p)
	if not okd then return entries, false, false end
	for f in iter, obj do
		if f ~= "." and f ~= ".." then
			if #entries >= MAX_LIST then
				truncated = true
				break
			end
			local fp = p .. "/" .. f
			local lst = fs.lstat(fp)
			if lst then
				local islink = (lst.type == "link")
				local st = islink and fs.stat(fp) or lst
				local d = st and is_dir(st) or false
				local size = 0
				if not d and st then size = st.size or 0 end
				local entry = {
					name = f,
					type = d and "dir" or "file",
					link = islink or nil,
					size = size,
					size_fmt = d and "" or fmt_size(size),
					mtime = lst.mtime or (st and st.mtime) or 0,
					mtime_fmt = os.date("%Y-%m-%d %H:%M", lst.mtime or (st and st.mtime) or 0),
					mode = string.format("%04d", (lst.modedec or (st and st.modedec) or 0)),
					icon = (d and "folder") or icon_for(f)
				}
				entries[#entries + 1] = entry
			end
		end
	end
	table.sort(entries, function(a, b)
		if a.type ~= b.type then return a.type == "dir" end
		return string.lower(a.name) < string.lower(b.name)
	end)
	return entries, true, truncated
end

function api_list()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	if not fs.access(p) then fail("ERR_NOTFOUND") return end
	if not is_dir_path(p) then fail("ERR_NOT_DIR") return end
	local entries, readable, truncated = list_dir(p)
	if not readable then fail("ERR_READ") return end
	json_out({
		path = p,
		parent = (p ~= "/") and parent_of(p) or nil,
		entries = entries,
		truncated = truncated or nil
	})
end

local function df_for(p)
	local total, used, avail = 0, 0, 0
	local h = io.popen("df -P " .. shellquote(p) .. " 2>/dev/null")
	if h then
		h:read("*l")
		local line = h:read("*l")
		while line do
			local t, u, a = string.match(line, "%S+%s+(%d+)%s+(%d+)%s+(%d+)")
			if t and u and a then
				total = (tonumber(t) or 0) * 1024
				used = (tonumber(u) or 0) * 1024
				avail = (tonumber(a) or 0) * 1024
				break
			end
			line = h:read("*l")
		end
		h:close()
	end
	return total, used, avail
end

function api_stat()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path")) or "/"
	if not fs.access(p) then p = "/" end
	local total, used, avail = df_for(p)
	local percent = 0
	if total > 0 then percent = math.floor(used * 1000 / total) / 10 end
	json_out({
		path = p,
		total = total, used = used, available = avail, percent = percent,
		total_fmt = fmt_size(total), used_fmt = fmt_size(used),
		available_fmt = fmt_size(avail)
	})
end

function api_search()
	if not need_token() then return end
	local q = http.formvalue("q") or ""
	local p = clean_path(http.formvalue("path")) or "/"
	if q == "" or #q > 128 then json_out({ results = {} }) return end
	local results = {}
	local count = 0
	local deadline = os.time() + 8
	local skip = {
		["/proc"] = true, ["/sys"] = true, ["/dev"] = true,
		["/tmp/.trash"] = true, ["/overlay/upper/tmp/.trash"] = true
	}
	local function walk(dir, depth)
		if count >= MAX_SEARCH or depth > SEARCH_DEPTH or os.time() > deadline then return end
		local okd, iter, obj = pcall(fs.dir, dir)
		if not okd then return end
		for f in iter, obj do
			if f ~= "." and f ~= ".." then
				local fp = dir .. "/" .. f
				if not skip[fp] then
					local lst = fs.lstat(fp)
					if lst then
						local islink = (lst.type == "link")
						local st = islink and fs.stat(fp) or lst
						local d = st and is_dir(st) or false
						if string.find(string.lower(f), string.lower(q), 1, true) then
							results[#results + 1] = {
								name = f,
								path = fp,
								type = d and "dir" or "file",
								size_fmt = d and "" or fmt_size(st and st.size or 0),
								icon = (d and "folder") or icon_for(f),
								link = islink or nil
							}
							count = count + 1
							if count >= MAX_SEARCH then return end
						end
						if d and not islink then
							walk(fp, depth + 1)
							if count >= MAX_SEARCH or os.time() > deadline then return end
						end
					end
				end
			end
		end
	end
	walk(p, 0)
	json_out({ results = results, query = q, truncated = (count >= MAX_SEARCH) or nil })
end

function api_dirsize()
	if not need_token() then return end
	local raw = http.formvalue("paths") or ""
	local sizes = {}
	local LIMIT = 5 * 1024 * 1024 * 1024
	local deadline = os.time() + 6
	local function calc(dir, depth)
		if depth > 10 or os.time() > deadline then return 0 end
		local sum = 0
		local okd, iter, obj = pcall(fs.dir, dir)
		if not okd then return 0 end
		local n = 0
		for f in iter, obj do
			if f ~= "." and f ~= ".." then
				local fp = dir .. "/" .. f
				local st = fs.stat(fp)
				if st then
					if is_dir(st) then
						sum = sum + calc(fp, depth + 1)
					else
						sum = sum + (st.size or 0)
					end
					if sum > LIMIT or os.time() > deadline then break end
				end
			end
			n = n + 1
			if n > 2000 then break end
		end
		return sum
	end
	local n = 0
	for line in string.gmatch(raw, "[^\n]+") do
		n = n + 1
		if n > 500 then break end
		local p = clean_path(line)
		if p then
			local st = fs.stat(p)
			if st then
				sizes[p] = is_dir(st) and calc(p, 0) or (st.size or 0)
			else
				sizes[p] = -1
			end
		end
	end
	json_out({ sizes = sizes })
end

function api_info()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	local lst = fs.lstat(p)
	if not lst then fail("ERR_NOTFOUND") return end
	local islink = (lst.type == "link")
	local st = islink and fs.stat(p) or lst
	if not st then st = lst end
	local d = is_dir(st)
	local target
	if islink then target = fs.readlink(p) end
	json_out({
		name = basename(p),
		path = p,
		type = d and "dir" or "file",
		link = islink or nil,
		target = target,
		size = d and "" or fmt_size(st.size or 0),
		size_raw = d and 0 or (st.size or 0),
		mtime = os.date("%Y-%m-%d %H:%M:%S", st.mtime or 0),
		mtime_raw = st.mtime or 0,
		mode = string.format("%04d", st.modedec or 0),
		mode_raw = st.modestr or "",
		uid = st.uid, gid = st.gid
	})
end

-- ---------------------------------------------------------------------------
-- download / preview / batch archive
-- ---------------------------------------------------------------------------

local MIME_TYPES = {
	jpg = "image/jpeg", jpeg = "image/jpeg", png = "image/png", gif = "image/gif",
	webp = "image/webp", bmp = "image/bmp", svg = "image/svg+xml", ico = "image/x-icon",
	avif = "image/avif",
	mp4 = "video/mp4", webm = "video/webm", mov = "video/quicktime", mkv = "video/x-matroska",
	ts = "video/mp2t", avi = "video/x-msvideo", m4v = "video/mp4",
	mp3 = "audio/mpeg", wav = "audio/wav", flac = "audio/flac", aac = "audio/aac",
	ogg = "audio/ogg", m4a = "audio/mp4", opus = "audio/ogg",
	pdf = "application/pdf", txt = "text/plain; charset=utf-8",
	log = "text/plain; charset=utf-8", md = "text/plain; charset=utf-8",
	json = "application/json"
}

-- Content-Disposition: ASCII fallback plus RFC5987 UTF-8 form.
local function cd_filename(name)
	local ascii = string.gsub(name, "[^%w%-%._~ ]", "_")
	if ascii == "" then ascii = "download" end
	local esc = string.gsub(name, "([^%w%-%._~])", function(c)
		return string.format("%%02X", string.byte(c))
	end)
	return 'filename="' .. ascii .. '"; filename*=UTF-8\'\'' .. esc
end

local function serve_file(p, st, ctype, name, inline)
	local f = io.open(p, "rb")
	if not f then
		fail("ERR_READ")
		return
	end
	local size = st.size or 0
	local start_pos, end_pos, partial = 0, size - 1, false
	local range = http.getenv("HTTP_RANGE")
	if range then
		local rs, re = string.match(range, "^bytes=(%d*)%-(%d*)$")
		if rs then
			if rs ~= "" then start_pos = tonumber(rs) or 0 end
			end_pos = (re ~= "") and (tonumber(re) or (size - 1)) or (size - 1)
			if start_pos <= end_pos and start_pos < size then
				if end_pos >= size then end_pos = size - 1 end
				partial = true
			end
		end
	end
	if partial then
		http.status(206, "Partial Content")
	end
	http.header("Content-Type", ctype or "application/octet-stream")
	http.header("Accept-Ranges", "bytes")
	http.header("Cache-Control", "no-store")
	http.header("X-Content-Type-Options", "nosniff")
	if inline then
		http.header("Content-Security-Policy", "sandbox")
	end
	http.header("Content-Disposition", (inline and "inline; " or "attachment; ") .. cd_filename(name))
	if partial then
		local len = end_pos - start_pos + 1
		http.header("Content-Range", string.format("bytes %d-%d/%d", start_pos, end_pos, size))
		http.header("Content-Length", tostring(len))
		f:seek("set", start_pos)
		local remain = len
		while remain > 0 do
			local chunk = f:read(math.min(262144, remain))
			if not chunk then break end
			http.write(chunk)
			remain = remain - #chunk
		end
	else
		http.header("Content-Length", tostring(size))
		while true do
			local chunk = f:read(262144)
			if not chunk then break end
			http.write(chunk)
		end
	end
	f:close()
end

function api_download()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	local st = fs.stat(p)
	if not st then fail("ERR_NOTFOUND") return end
	if is_dir(st) then fail("ERR_NOT_FILE") return end
	serve_file(p, st, "application/octet-stream", basename(p), false)
end

function api_raw()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	local st = fs.stat(p)
	if not st then fail("ERR_NOTFOUND") return end
	if is_dir(st) then fail("ERR_NOT_FILE") return end
	local ext = string.lower(string.match(p, "%.([%w]+)$") or "")
	local ctype = MIME_TYPES[ext] or "application/octet-stream"
	serve_file(p, st, ctype, basename(p), true)
end

-- Batch download: selected items share one directory (the listing the user
-- selected them in), so tar can be run with -C <dir> and plain names.
function api_zipdl()
	if not need_token() then return end
	local raw = http.formvalue("paths") or ""
	local list = {}
	for line in string.gmatch(raw, "[^\n]+") do
		if #list >= 200 then break end
		local p = clean_path(line)
		if p and p ~= "/" and fs.access(p) then
			list[#list + 1] = p
		end
	end
	if #list == 0 then fail("ERR_PATH") return end
	local dir = parent_of(list[1])
	for _, p in ipairs(list) do
		if parent_of(p) ~= dir then
			fail("ERR_SAME_DIR")
			return
		end
	end
	if not mkdir_p(DL_ROOT) then fail("ERR_WRITE") return end
	local out = DL_ROOT .. "/dl-" .. hexrand(8) .. ".tar.gz"
	local args = {}
	for _, p in ipairs(list) do
		args[#args + 1] = shellquote("./" .. basename(p))
	end
	local cmd = "cd " .. shellquote(dir) .. " && tar czf " .. shellquote(out) .. " " .. table.concat(args, " ")
	if not sh_ok(cmd) then
		pcall(fs.unlink, out)
		fail("ERR_ARCHIVE")
		return
	end
	local st = fs.stat(out)
	local name = "files-" .. os.date("%Y%m%d-%H%M%S") .. ".tar.gz"
	serve_file(out, st, "application/gzip", name, false)
	pcall(fs.unlink, out)
end

-- ---------------------------------------------------------------------------
-- text files
-- ---------------------------------------------------------------------------

function api_readfile()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	local st = fs.stat(p)
	if not st or is_dir(st) then fail("ERR_NOT_FILE") return end
	local f = io.open(p, "rb")
	if not f then fail("ERR_READ") return end
	local content = f:read(524289)
	f:close()
	if not content then content = "" end
	if #content > 524288 then fail("ERR_TOO_LARGE") return end
	if string.find(content, "\0", 1, true) then fail("ERR_BINARY") return end
	json_out({ content = content, size = #content })
end

function api_writefile()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p then fail("ERR_PATH") return end
	local content = http.content() or ""
	if #content > MAX_EDIT then fail("ERR_TOO_LARGE") return end
	local st = fs.stat(p)
	if st and is_dir(st) then fail("ERR_NOT_FILE") return end
	local f = io.open(p, "wb")
	if not f then fail("ERR_WRITE") return end
	local okw = f:write(content)
	f:close()
	if not okw then fail("ERR_WRITE") return end
	ok({ size = #content })
end

-- ---------------------------------------------------------------------------
-- basic file operations
-- ---------------------------------------------------------------------------

function api_mkdir()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local name = clean_name(http.formvalue("name"))
	local mode = clean_mode(http.formvalue("mode"))
	if not p or not name then fail("ERR_NAME") return end
	local target = p .. "/" .. name
	if fs.access(target) then fail("ERR_EXISTS") return end
	if not is_dir_path(p) then fail("ERR_NOT_DIR") return end
	if not fs.mkdir(target) then fail("ERR_WRITE") return end
	if mode then
		local mok = pcall(fs.chmod, target, mode)
		if not mok then fail("ERR_CHMOD") return end
	end
	ok({ path = target })
end

function api_mkfile()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local name = clean_name(http.formvalue("name"))
	local mode = clean_mode(http.formvalue("mode"))
	if not p or not name then fail("ERR_NAME") return end
	local target = p .. "/" .. name
	if fs.access(target) then fail("ERR_EXISTS") return end
	if not is_dir_path(p) then fail("ERR_NOT_DIR") return end
	local f = io.open(target, "wb")
	if not f then fail("ERR_WRITE") return end
	f:close()
	if mode then
		local mok = pcall(fs.chmod, target, mode)
		if not mok then fail("ERR_CHMOD") return end
	end
	ok({ path = target })
end

function api_chmod()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local mode = clean_mode(http.formvalue("mode"))
	if not p or not mode then fail("ERR_CHMOD") return end
	if not fs.access(p) then fail("ERR_NOTFOUND") return end
	local mok = pcall(fs.chmod, p, mode)
	if not mok then fail("ERR_CHMOD") return end
	ok()
end

function api_rename()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local new = clean_name(http.formvalue("new"))
	if not p or not new or p == "/" then fail("ERR_NAME") return end
	if not fs.access(p) then fail("ERR_NOTFOUND") return end
	local target = parent_of(p) .. "/" .. new
	if target == p then ok({ path = p }) return end
	if fs.access(target) then fail("ERR_EXISTS") return end
	if not fs.rename(p, target) then
		if not sh_ok("mv " .. shellquote(p) .. " " .. shellquote(target)) then
			fail("ERR_WRITE")
			return
		end
	end
	ok({ path = target, name = new })
end

local function inside_of(child, parent)
	if parent == "/" then return child ~= "/" end
	return child == parent or string.sub(child, 1, #parent + 1) == parent .. "/"
end

function api_copy()
	if not need_token() then return end
	local src = clean_path(http.formvalue("src"))
	local dest = clean_path(http.formvalue("dest"))
	if not src or not dest or src == "/" then fail("ERR_PATH") return end
	if not fs.access(src) then fail("ERR_NOTFOUND") return end
	if fs.access(dest) then fail("ERR_EXISTS") return end
	local ddir = parent_of(dest)
	if not is_dir_path(ddir) then fail("ERR_NOT_DIR") return end
	if inside_of(dest, src) then fail("ERR_SELF") return end
	if not sh_ok("cp -a " .. shellquote(src) .. " " .. shellquote(dest)) then
		fail("ERR_WRITE")
		return
	end
	ok({ to = dest })
end

function api_move()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local dest = clean_path(http.formvalue("dest"))
	if not p or not dest or p == "/" then fail("ERR_PATH") return end
	if not fs.access(p) then fail("ERR_NOTFOUND") return end
	if not is_dir_path(dest) then fail("ERR_NOT_DIR") return end
	local target = dest .. "/" .. basename(p)
	if target == p then ok({ to = target }) return end
	if inside_of(dest, p) then fail("ERR_SELF") return end
	if fs.access(target) then fail("ERR_EXISTS") return end
	if not sh_ok("mv " .. shellquote(p) .. " " .. shellquote(target)) then
		fail("ERR_WRITE")
		return
	end
	ok({ to = target })
end

function api_symlink()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local name = clean_name(http.formvalue("name"))
	if not p or not name or p == "/" then fail("ERR_NAME") return end
	if not fs.access(p) then fail("ERR_NOTFOUND") return end
	local target = parent_of(p) .. "/" .. name
	if fs.access(target) then fail("ERR_EXISTS") return end
	if not sh_ok("ln -s " .. shellquote(p) .. " " .. shellquote(target)) then
		fail("ERR_WRITE")
		return
	end
	ok({ path = target })
end

-- ---------------------------------------------------------------------------
-- trash (recycle bin)
-- ---------------------------------------------------------------------------

local function fs_mount_root(p)
	local out = capture("df -P " .. shellquote(p) .. " 2>/dev/null | awk 'NR==2{print $NF}'")
	out = string.gsub(out, "%s+$", "")
	if out ~= "" then return out end
	return "/"
end

local function trash_root_of(p)
	local m = fs_mount_root(p)
	if m == "/" or m == "/overlay" then return "/tmp/.trash" end
	if string.sub(m, 1, 1) ~= "/" then return "/tmp/.trash" end
	return m .. "/.trash"
end

local function trash_roots()
	local roots = { "/tmp/.trash" }
	local seen = { ["/tmp/.trash"] = true }
	local h = io.popen("df -P 2>/dev/null | awk 'NR>1 && $6 != \"/\" {print $6}'")
	if h then
		for m in h:lines() do
			if m ~= "" and string.sub(m, 1, 1) == "/" then
				local r = m .. "/.trash"
				if not seen[r] then
					seen[r] = true
					roots[#roots + 1] = r
				end
			end
		end
		h:close()
	end
	return roots
end

local function trash_split(p)
	local i = string.find(p, "/.trash/", 1, true)
	if not i then return nil, nil end
	local root = string.sub(p, 1, i + 6)
	local rel = string.sub(p, i + 8)
	return root, rel
end

function api_trash_list()
	if not need_token() then return end
	local entries = {}
	local count = 0
	for _, root in ipairs(trash_roots()) do
		if count < 500 and fs.access(root) then
			local okd, iter, obj = pcall(fs.dir, root)
			if okd then
				for f in iter, obj do
					if f ~= "." and f ~= ".." and f ~= ".meta" then
						if count >= 500 then break end
						local full = root .. "/" .. f
						local meta = read_file(root .. "/.meta/" .. f, 4096)
						if meta then
							local orig = string.match(meta, "^([^\n\r]+)")
							local st = fs.stat(full)
							local d = st and is_dir(st)
							count = count + 1
							entries[#entries + 1] = {
								name = f,
								original = orig or "",
								type = d and "dir" or "file",
								size_fmt = d and "" or fmt_size(st and st.size or 0),
								path = full,
								icon = (d and "folder") or icon_for(f)
							}
						end
					end
				end
			end
		end
	end
	json_out({ entries = entries })
end

function api_trash_restore()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	if not p or not fs.access(p) then fail("ERR_NOTFOUND") return end
	local root, rel = trash_split(p)
	if not root or not rel or rel == "" then fail("ERR_PATH") return end
	local meta = read_file(root .. "/.meta/" .. basename(p), 4096)
	local target = meta and string.match(meta, "^([^\n\r]+)")
	if not target then fail("ERR_PATH") return end
	target = clean_path(target)
	if not target or target == "/" then fail("ERR_PATH") return end
	if fs.access(target) then fail("ERR_EXISTS") return end
	local dir = parent_of(target)
	if not mkdir_p(dir) then fail("ERR_WRITE") return end
	if not sh_ok("mv " .. shellquote(p) .. " " .. shellquote(target)) then
		fail("ERR_WRITE")
		return
	end
	pcall(fs.unlink, root .. "/.meta/" .. basename(p))
	ok({ path = target })
end

function api_trash_delete()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local root, rel = trash_split(p or "")
	if not p or not root or not rel or rel == "" then fail("ERR_PATH") return end
	pcall(fs.unlink, root .. "/.meta/" .. basename(p))
	if not sh_ok("rm -rf " .. shellquote(p)) then fail("ERR_WRITE") return end
	ok()
end

function api_trash_empty()
	if not need_token() then return end
	for _, root in ipairs(trash_roots()) do
		if fs.access(root) then
			sh_ok("rm -rf " .. shellquote(root) .. " && mkdir -p " .. shellquote(root) .. "/.meta")
			pcall(fs.chmod, root, "700")
		end
	end
	ok()
end

-- ---------------------------------------------------------------------------
-- background tasks (compress / extract / delete-to-trash)
-- ---------------------------------------------------------------------------

function current_install_dir()
	local raw = read_file(INST_STATE, 4096)
	if not raw then return nil end
	return string.match(raw, "^DIR=([^\n]*)")
end

local function ztask_dir(id)
	return ZT_ROOT .. "/" .. id
end

local function new_task_id()
	return string.format("%x%04x", os.time(), math.random(0xffff))
end

local ZT_HEAD = [[
#!/bin/sh
D=@D@
exec >>"$D/log" 2>&1
echo $$ > "$D/pid"
RC=0
]]

local ZT_COMPRESS = [[
OUT=@OUT@
FIRST=
while IFS= read -r P; do
	[ -n "$FIRST" ] && continue
	FIRST="$P"
done < "$D/paths"
DIR=$(dirname "$FIRST")
echo "$DIR" > "$D.dir"
TOT=0
while IFS= read -r P; do
	C=$(find "$P" 2>/dev/null | wc -l)
	TOT=$((TOT + C))
done < "$D/paths"
echo "$TOT" > "$D/total"
set --
while IFS= read -r P; do
	set -- "$@" "./${P##*/}"
done < "$D/paths"
cd "$DIR" || RC=1
[ $RC -eq 0 ] && tar czf "$OUT" -v "$@"
RC=$?
if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi
exit $RC
]]

local ZT_EXTRACT = [[
P=@PATH@
DIR=$(dirname "$P")
echo "$DIR" > "$D.dir"
LOWER=$(echo "$P" | tr 'A-Z' 'a-z')
case "$LOWER" in
	*.tar.gz|*.tgz) TOT=$(tar tzf "$P" 2>/dev/null | wc -l) ;;
	*.tar.bz2)      TOT=$(tar tjf "$P" 2>/dev/null | wc -l) ;;
	*.tar.xz|*.txz) TOT=$(tar tJf "$P" 2>/dev/null | wc -l) ;;
	*.tar)          TOT=$(tar tf "$P" 2>/dev/null | wc -l) ;;
	*.zip)          TOT=$(unzip -l "$P" 2>/dev/null | tail -1 | awk '{print $2}') ;;
	*.gz)           TOT=1 ;;
	*.rar)          TOT=$(unrar lb "$P" 2>/dev/null | wc -l) ;;
	*)              TOT=0 ;;
esac
[ "$TOT" -gt 0 ] 2>/dev/null && echo "$TOT" > "$D/total"
cd "$DIR" || RC=1
if [ $RC -eq 0 ]; then
case "$LOWER" in
	*.tar.gz|*.tgz) tar xzvf "$P" ;;
	*.tar.bz2)      tar xjvf "$P" ;;
	*.tar.xz|*.txz) tar xJvf "$P" ;;
	*.tar)          tar xvf "$P" ;;
	*.zip)          unzip -o "$P" ;;
	*.gz)           gzip -dk "$P" && echo "$P" ;;
	*.rar)          unrar x -o+ "$P" "$DIR/" ;;
	*)              RC=2 ;;
esac
RC=$?
fi
if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi
echo "[fileassistant] exit $RC"
exit $RC
]]

local ZT_DELETE = [[
while IFS= read -r P; do
	if [ ! -e "$P" ]; then
		echo "missing: $P"
		RC=1
		continue
	fi
	MNT=$(df -P "$P" 2>/dev/null | awk 'NR==2{print $NF}')
	if [ -z "$MNT" ] || [ "$MNT" = "/" ] || [ "$MNT" = "/overlay" ]; then
		TRASH=/tmp/.trash
	else
		TRASH="$MNT/.trash"
	fi
	N=${P##*/}
	DST="$TRASH/$N"
	i=1
	while [ -e "$DST" ]; do DST="$TRASH/${N}_$i"; i=$((i+1)); done
	mkdir -p "$TRASH/.meta" || { echo "fail: $P"; RC=1; continue; }
	if mv "$P" "$DST" && printf '%s\n' "$P" > "$TRASH/.meta/${DST##*/}"; then
		echo "ok: $P"
	else
		echo "fail: $P"
		RC=1
	fi
done < "$D/paths"
if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi
exit $RC
]]

local function start_ztask(op, paths, out)
	local id = new_task_id()
	local d = ztask_dir(id)
	if not mkdir_p(d) then return nil end
	local paths_file = d .. "/paths"
	if not write_file(paths_file, table.concat(paths, "\n") .. "\n") then return nil end
	local body
	if op == "compress" then
		body = ZT_COMPRESS
		body = string.gsub(body, "@OUT@", function() return shellquote(out) end)
	elseif op == "extract" then
		body = ZT_EXTRACT
		body = string.gsub(body, "@PATH@", function() return shellquote(paths[1]) end)
	else
		body = ZT_DELETE
	end
	local script = string.gsub(ZT_HEAD, "@D@", function() return shellquote(d) end) .. body
	if not write_file(d .. "/script.sh", script) then return nil end
	if not write_file(d .. "/state", "running") then return nil end
	write_file(d .. "/log", "")
	os.execute("setsid sh " .. shellquote(d .. "/script.sh") .. " </dev/null >/dev/null 2>&1 &")
	return id
end

function api_ztask_start()
	if not need_token() then return end
	local op = http.formvalue("op") or ""
	local raw = http.formvalue("paths") or ""
	if op ~= "compress" and op ~= "extract" and op ~= "delete" then fail("ERR_OP") return end
	local paths = {}
	for line in string.gmatch(raw, "[^\n]+") do
		if #paths >= 200 then break end
		local p = clean_path(line)
		if p then paths[#paths + 1] = p end
	end
	if #paths == 0 then fail("ERR_PATH") return end
	for _, p in ipairs(paths) do
		if p == "/" or string.find(p, "/.trash", 1, true) then fail("ERR_PATH") return end
		if not fs.access(p) then fail("ERR_NOTFOUND") return end
	end
	if op == "extract" then
		if #paths ~= 1 then fail("ERR_OP") return end
		local lower = string.lower(paths[1])
		local supported = lower:find("%.tar%.gz$") or lower:find("%.tgz$")
			or lower:find("%.tar%.bz2$") or lower:find("%.tar%.xz$")
			or lower:find("%.txz$") or lower:find("%.tar$")
			or lower:find("%.zip$") or lower:find("%.gz$")
			or lower:find("%.rar$")
		if not supported then fail("ERR_UNSUPPORTED") return end
	end
	local out
	if op == "compress" then
		local dir = parent_of(paths[1])
		for _, p in ipairs(paths) do
			if parent_of(p) ~= dir then fail("ERR_SAME_DIR") return end
		end
		local rawout = http.formvalue("out")
		if rawout and rawout ~= "" then
			local cp = clean_path(rawout)
			if not cp or fs.access(cp) then fail("ERR_EXISTS") return end
			out = cp
		else
			local name = basename(paths[1])
			local base = name
			out = dir .. "/" .. base .. ".tar.gz"
			local i = 1
			while fs.access(out) do
				out = dir .. "/" .. base .. "_" .. i .. ".tar.gz"
				i = i + 1
			end
		end
		if not is_dir_path(parent_of(out)) then fail("ERR_NOT_DIR") return end
	end
	local id = start_ztask(op, paths, out)
	if not id then fail("ERR_OP") return end
	ok({ task = id, out = out })
end

local function read_small(p, max)
	local data = read_file(p, max)
	return data
end

function api_ztask_status()
	if not need_token() then return end
	local id = http.formvalue("task") or ""
	if not string.match(id, "^%x+$") or #id > 40 then fail("ERR_PATH") return end
	local d = ztask_dir(id)
	if not fs.access(d) then json_out({ state = "unknown", done = 0, total = -1 }) return end
	local state = (read_small(d .. "/state", 64) or "unknown")
	state = string.gsub(state, "%s+$", "")
	local done = 0
	local h = io.popen("wc -l < " .. shellquote(d .. "/log") .. " 2>/dev/null")
	if h then
		local out = h:read("*l")
		h:close()
		done = tonumber(out) or 0
	end
	local total = -1
	local ts = read_small(d .. "/total", 64)
	if ts then total = tonumber(string.match(ts, "%d+")) or -1 end
	local msg
	if state == "error" then
		local tail = capture("tail -n 4 " .. shellquote(d .. "/log") .. " 2>/dev/null")
		tail = string.gsub(tail, "\n+$", "")
		msg = tail ~= "" and tail or nil
	end
	json_out({ state = state, done = done, total = total, msg = msg })
end

function api_ztask_cancel()
	if not need_token() then return end
	local id = http.formvalue("task") or ""
	if not string.match(id, "^%x+$") or #id > 40 then fail("ERR_PATH") return end
	local d = ztask_dir(id)
	local pf = read_small(d .. "/pid", 32)
	local pid = pf and tonumber(string.match(pf, "%d+")) or nil
	if pid and pid > 0 then
		os.execute("kill -TERM -" .. pid .. " 2>/dev/null; sleep 1; kill -KILL -" .. pid .. " 2>/dev/null")
	end
	write_file(d .. "/state", "cancelled")
	ok()
end

-- ---------------------------------------------------------------------------
-- uploads
-- ---------------------------------------------------------------------------

local function session_dir(id)
	return SESS_ROOT .. "/" .. id
end

local function read_meta(sess)
	local raw = read_file(sess .. "/meta", 4096)
	if not raw then return nil end
	local meta = {}
	for line in string.gmatch(raw, "[^\n]+") do
		local k, v = string.match(line, "^([%w_]+)=(.*)$")
		if k then meta[k] = v end
	end
	if not meta.id then return nil end
	return meta
end

local function new_session(kind, dir, name, size)
	mkdir_p(SESS_ROOT)
	local id = "s" .. hexrand(8)
	local sess = session_dir(id)
	if not mkdir_p(sess) then return nil end
	pcall(fs.chmod, sess, "700")
	local token = hexrand(16)
	local meta = "id=" .. id .. "\n"
		.. "kind=" .. kind .. "\n"
		.. "dir=" .. (dir or "") .. "\n"
		.. "name=" .. name .. "\n"
		.. "size=" .. tostring(size) .. "\n"
	write_file(sess .. "/meta", meta)
	write_file(sess .. "/token", token .. "\n")
	write_file(sess .. "/size", tostring(size) .. "\n")
	write_file(sess .. "/data", "")
	pcall(fs.chmod, sess .. "/token", "600")
	return id, token
end

function api_upload_start()
	if not need_token() then return end
	local p = clean_path(http.formvalue("path"))
	local name = clean_name(http.formvalue("name"))
	local size = tonumber(http.formvalue("size") or "") or 0
	if not p or not name then fail("ERR_NAME") return end
	if not is_dir_path(p) then fail("ERR_NOT_DIR") return end
	if size < 0 or size > MAX_UPLOAD then fail("ERR_TOO_LARGE") return end
	prune_old()
	local id, token = new_session("file", p, name, size)
	if not id then fail("ERR_WRITE") return end
	json_out({ ok = true, id = id, token = token, cgi_chunk = 8388608, lua_chunk = 57344 })
end

-- Fallback for servers where the upload CGI is not reachable: small chunks
-- are appended through LuCI itself (ucode caps request bodies at 100 KiB).
function api_upload_chunk()
	if not need_token() then return end
	local id = http.formvalue("id") or ""
	local offset = tonumber(http.formvalue("offset") or "") or 0
	if not string.match(id, "^[A-Za-z0-9_-]+$") or #id > 64 then fail("ERR_PATH") return end
	local sess = session_dir(id)
	local meta = read_meta(sess)
	if not meta then fail("ERR_NOTFOUND") return end
	local data = http.content() or ""
	if #data == 0 then fail("ERR_EMPTY") return end
	if #data > 65536 then fail("ERR_TOO_LARGE") return end
	local datafile = sess .. "/data"
	local st = fs.stat(datafile)
	local cur = st and st.size or 0
	if cur ~= offset then
		json_out({ error = "ERR_OFFSET", code = "ERR_OFFSET", size = cur })
		return
	end
	local f = io.open(datafile, "r+b") or io.open(datafile, "wb")
	if not f then fail("ERR_WRITE") return end
	f:seek("set", offset)
	local okw = f:write(data)
	f:close()
	if not okw then fail("ERR_WRITE") return end
	local st2 = fs.stat(datafile)
	json_out({ ok = true, size = (st2 and st2.size) or (offset + #data) })
end

function api_upload_status()
	if not need_token() then return end
	local id = http.formvalue("id") or ""
	if not string.match(id, "^[A-Za-z0-9_-]+$") or #id > 64 then fail("ERR_PATH") return end
	local meta = read_meta(session_dir(id))
	if not meta then fail("ERR_NOTFOUND") return end
	local st = fs.stat(session_dir(id) .. "/data")
	json_out({ size = (st and st.size) or 0, declared = tonumber(meta.size) or 0, name = meta.name })
end

function api_upload_finish()
	if not need_token() then return end
	local id = http.formvalue("id") or ""
	if not string.match(id, "^[A-Za-z0-9_-]+$") or #id > 64 then fail("ERR_PATH") return end
	local sess = session_dir(id)
	local meta = read_meta(sess)
	if not meta or meta.kind ~= "file" then fail("ERR_NOTFOUND") return end
	local declared = tonumber(meta.size) or 0
	local datafile = sess .. "/data"
	local st = fs.stat(datafile)
	local actual = st and st.size or 0
	if declared > 0 and actual ~= declared then
		json_out({ error = "ERR_SIZE", code = "ERR_SIZE", size = actual, declared = declared })
		return
	end
	local dir = clean_path(meta.dir)
	if not dir or not is_dir_path(dir) then fail("ERR_NOT_DIR") return end
	local name = clean_name(meta.name)
	if not name then fail("ERR_NAME") return end
	local final_name = dedupe_name(dir, name)
	local target = dir .. "/" .. final_name
	local f = io.open(datafile, "rb")
	if not f then fail("ERR_READ") return end
	local out = io.open(target, "wb")
	if not out then
		f:close()
		fail("ERR_WRITE")
		return
	end
	while true do
		local chunk = f:read(131072)
		if not chunk then break end
		if not out:write(chunk) then
			f:close()
			out:close()
			pcall(fs.unlink, target)
			fail("ERR_WRITE")
			return
		end
	end
	f:close()
	out:close()
	pcall(fs.chmod, target, "644")
	sh_ok("rm -rf " .. shellquote(sess))
	ok({ path = target, name = final_name, size = actual })
end

function api_upload_cancel()
	if not need_token() then return end
	local id = http.formvalue("id") or ""
	if not string.match(id, "^[A-Za-z0-9_-]+$") or #id > 64 then ok() return end
	sh_ok("rm -rf " .. shellquote(session_dir(id)))
	ok()
end

-- ---------------------------------------------------------------------------
-- installer
-- ---------------------------------------------------------------------------

local function os_release()
	local raw = read_file("/etc/openwrt_release", 8192) or ""
	local rel = string.match(raw, "DISTRIB_RELEASE=['\"]?([%w%.%-]+)")
	local desc = string.match(raw, "DISTRIB_DESCRIPTION=['\"]?([^'\"\n]+)")
	return rel, desc
end

-- Returns capabilities plus the policy era. OpenWrt 25.12+ uses apk only,
-- 24.10 and older use opkg only; the era also decides which package tile the
-- UI may show and which uploads the backend accepts.
local function install_caps()
	local rel, desc = os_release()
	local maj, min = nil, nil
	if rel then maj, min = string.match(rel, "^(%d+)%.(%d+)") end
	maj, min = tonumber(maj), tonumber(min)
	local has_opkg = command_exists("opkg")
	local has_apk = command_exists("apk")
	local era = "unknown"
	if maj then
		if maj > 25 or (maj == 25 and min >= 12) then
			era = "apk"
		else
			era = "ipk"
		end
	end
	local ipk, apk
	if era == "apk" then
		ipk, apk = false, has_apk
	elseif era == "ipk" then
		ipk, apk = has_opkg, false
	else
		ipk, apk = has_opkg, has_apk
	end
	return {
		release = rel, description = desc, era = era,
		opkg = has_opkg, apk_bin = has_apk,
		ipk = ipk, apk = apk
	}
end

local function install_kind_of(name)
	local ext = string.lower(string.match(name, "%.([%w]+)$") or "")
	if ext == "ipk" then return "ipk" end
	if ext == "apk" then return "apk" end
	if ext == "sh" or ext == "run" then return "script" end
	return nil
end

local function check_install_kind(name)
	local kind = install_kind_of(name)
	if not kind then return nil, "ERR_UNSUPPORTED" end
	local caps = install_caps()
	if kind == "ipk" and not caps.ipk then
		return nil, (caps.era == "apk") and "ERR_IPK_DISABLED" or "ERR_NO_OPKG"
	end
	if kind == "apk" and not caps.apk then
		return nil, (caps.era == "ipk") and "ERR_APK_DISABLED" or "ERR_NO_APK"
	end
	return kind, nil, caps
end

local function read_install_state()
	local t = {}
	local raw = read_file(INST_STATE, 8192)
	if not raw then return t end
	for line in string.gmatch(raw, "[^\n]+") do
		local k, v = string.match(line, "^([%w_]+)=(.*)$")
		if k then t[k] = v end
	end
	return t
end

local function write_install_state(t)
	mkdir_p(INST_ROOT)
	local parts = {}
	for _, k in ipairs({ "DIR", "NAME", "KIND", "START" }) do
		if t[k] then parts[#parts + 1] = k .. "=" .. t[k] end
	end
	return write_file(INST_STATE, table.concat(parts, "\n") .. "\n")
end

local function install_alive()
	local st = read_install_state()
	if not st.DIR then return false end
	if fs.access(st.DIR .. "/rc") then return false end
	if fs.access(st.DIR .. "/cancelled") then return false end
	local pidraw = read_file(st.DIR .. "/pid", 64)
	local pid = pidraw and tonumber(string.match(pidraw, "%d+"))
	if not pid then
		-- Script has not written its pid yet; give it a minute before
		-- declaring it dead (covers a failed setsid launch).
		local stt = fs.stat(st.DIR .. "/run.sh")
		if not stt then return false end
		return (os.time() - (stt.mtime or 0)) < 60
	end
	return fs.access("/proc/" .. pid) and true or false
end

local function sanitize_args(args)
	if not args or args == "" then return "" end
	if #args > 500 then return nil end
	if not string.match(args, "^[%w%-%._/:=@+%%%s]+$") then return nil end
	local parts = {}
	for word in string.gmatch(args, "%S+") do
		parts[#parts + 1] = shellquote(word)
	end
	return table.concat(parts, " ")
end

local function install_command(kind, file, args)
	if kind == "ipk" then
		return "opkg install " .. shellquote(file)
	elseif kind == "apk" then
		return "apk add --allow-untrusted " .. shellquote(file)
	else
		return shellquote(file) .. (args and args ~= "" and (" " .. args) or "")
	end
end

local function start_runner(dir, kind, cmd, name)
	mkdir_p(dir)
	pcall(fs.unlink, dir .. "/cancelled")
	pcall(fs.unlink, dir .. "/rc")
	write_file(dir .. "/output.log", "")
	local script = "#!/bin/sh\n"
		.. "D=" .. shellquote(dir) .. "\n"
		.. "exec >>\"$D/output.log\" 2>&1\n"
		.. "echo " .. shellquote("[fileassistant] started " .. os.date("%Y-%m-%d %H:%M:%S")) .. "\n"
		.. "echo " .. shellquote("[fileassistant] " .. kind .. ": " .. name) .. "\n"
		.. "echo $$ > \"$D/pid\"\n"
		.. "(" .. cmd .. ")\n"
		.. "RC=$?\n"
		.. "echo \"[fileassistant] exited with status $RC at $(date '+%Y-%m-%d %H:%M:%S')\"\n"
		.. "echo $RC > \"$D/rc\"\n"
		.. "exit $RC\n"
	if not write_file(dir .. "/run.sh", script) then return false end
	write_install_state({
		DIR = dir,
		NAME = name,
		KIND = kind,
		START = os.date("%Y-%m-%d %H:%M:%S")
	})
	os.execute("setsid sh " .. shellquote(dir .. "/run.sh") .. " </dev/null >/dev/null 2>&1 &")
	return true
end

function api_capabilities()
	if not need_token() then return end
	local caps = install_caps()
	caps.version = APP_VERSION
	json_out(caps)
end

function api_install_start()
	if not need_token() then return end
	local name = clean_name(http.formvalue("name"))
	local size = tonumber(http.formvalue("size") or "") or 0
	if not name then fail("ERR_NAME") return end
	local kind, code = check_install_kind(name)
	if not kind then fail(code or "ERR_UNSUPPORTED") return end
	if size > MAX_INSTALL then fail("ERR_TOO_LARGE") return end
	prune_old()
	local id, token = new_session("install", "", name, size)
	if not id then fail("ERR_WRITE") return end
	json_out({ ok = true, id = id, token = token, kind = kind, cgi_chunk = 8388608, lua_chunk = 57344 })
end

function api_install_run()
	if not need_token() then return end
	if install_alive() then fail("ERR_BUSY") return end
	local id = http.formvalue("id") or ""
	if not string.match(id, "^[A-Za-z0-9_-]+$") or #id > 64 then fail("ERR_PATH") return end
	local sess = session_dir(id)
	local meta = read_meta(sess)
	if not meta or meta.kind ~= "install" then fail("ERR_NOTFOUND") return end
	local name = clean_name(meta.name)
	if not name then fail("ERR_NAME") return end
	local kind, code = check_install_kind(name)
	if not kind then fail(code or "ERR_UNSUPPORTED") return end
	local declared = tonumber(meta.size) or 0
	local st = fs.stat(sess .. "/data")
	local actual = st and st.size or 0
	if declared > 0 and actual ~= declared then
		json_out({ error = "ERR_SIZE", code = "ERR_SIZE", size = actual, declared = declared })
		return
	end
	if actual == 0 then fail("ERR_EMPTY") return end
	local args = sanitize_args(http.formvalue("args"))
	if kind == "script" and args == nil then fail("ERR_ARGS") return end
	local dir = INST_ROOT .. "/" .. id
	mkdir_p(dir)
	local file = dir .. "/" .. name
	local fin = io.open(sess .. "/data", "rb")
	if not fin then fail("ERR_READ") return end
	local fout = io.open(file, "wb")
	if not fout then
		fin:close()
		fail("ERR_WRITE")
		return
	end
	while true do
		local chunk = fin:read(131072)
		if not chunk then break end
		fout:write(chunk)
	end
	fin:close()
	fout:close()
	pcall(fs.chmod, file, "700")
	sh_ok("rm -rf " .. shellquote(sess))
	local cmd = install_command(kind, file, args)
	if not start_runner(dir, kind, cmd, name) then fail("ERR_WRITE") return end
	ok({ id = id, name = name })
end

function api_install_fetch()
	if not need_token() then return end
	if install_alive() then fail("ERR_BUSY") return end
	local url = http.formvalue("url") or ""
	if #url == 0 or #url > 1000 or has_control(url) then fail("ERR_URL") return end
	if not string.match(url, "^https?://[^%s]+$") then fail("ERR_URL") return end
	local base = string.match(url, "([^/%?#]+)[%?#]?[^/]*$") or ""
	base = string.gsub(base, "%%%x%x", "_")
	local name = clean_name(base)
	if not name then fail("ERR_NAME") return end
	local kind, code = check_install_kind(name)
	if not kind then fail(code or "ERR_UNSUPPORTED") return end
	local args = sanitize_args(http.formvalue("args"))
	if kind == "script" and args == nil then fail("ERR_ARGS") return end
	local id = "f" .. hexrand(8)
	local dir = INST_ROOT .. "/" .. id
	mkdir_p(dir)
	local target = dir .. "/" .. name
	local dl
	if command_exists("curl") then
		dl = "curl -fL --connect-timeout 20 -o " .. shellquote(target) .. " " .. shellquote(url)
	elseif command_exists("wget") then
		dl = "wget -O " .. shellquote(target) .. " " .. shellquote(url)
	else
		fail("ERR_NO_DOWNLOADER")
		return
	end
	local cmd = dl .. "\n"
	cmd = cmd .. "chmod 700 " .. shellquote(target) .. "\n"
	cmd = cmd .. install_command(kind, target, args)
	local script_kind = (kind == "script") and "script" or kind
	if not start_runner(dir, "fetch/" .. script_kind, cmd, name) then fail("ERR_WRITE") return end
	ok({ id = id, name = name })
end

function api_install_status()
	if not need_token() then return end
	local st = read_install_state()
	if not st.DIR then json_out({ state = "idle" }) return end
	local rcraw = read_file(st.DIR .. "/rc", 64)
	local rc = rcraw and tonumber(string.match(rcraw, "%-?%d+"))
	local state
	if fs.access(st.DIR .. "/cancelled") then
		state = "cancelled"
	elseif rc ~= nil then
		state = (rc == 0) and "done" or "error"
	elseif install_alive() then
		state = "running"
	else
		state = "stopped"
	end
	local logsz = 0
	local lst = fs.stat(st.DIR .. "/output.log")
	if lst then logsz = lst.size or 0 end
	json_out({
		state = state, rc = rc, name = st.NAME, kind = st.KIND,
		dir = st.DIR, started = st.START, log_size = logsz
	})
end

function api_install_log()
	if not need_token() then return end
	local st = read_install_state()
	if not st.DIR then json_out({ data = "", offset = 0, state = "idle" }) return end
	local offset = tonumber(http.formvalue("offset") or "") or 0
	local log = st.DIR .. "/output.log"
	local lst = fs.stat(log)
	local size = lst and lst.size or 0
	if offset < 0 or offset > size then offset = 0 end
	local data = ""
	if size > offset then
		local f = io.open(log, "rb")
		if f then
			f:seek("set", offset)
			data = f:read(math.min(65536, size - offset)) or ""
			f:close()
		end
	end
	local rcraw = read_file(st.DIR .. "/rc", 64)
	local rc = rcraw and tonumber(string.match(rcraw, "%-?%d+"))
	json_out({
		data = data, offset = size, rc = rc,
		running = install_alive() and true or false,
		cancelled = fs.access(st.DIR .. "/cancelled") and true or false
	})
end

function api_install_cancel()
	if not need_token() then return end
	local st = read_install_state()
	if not st.DIR then ok() return end
	local pidraw = read_file(st.DIR .. "/pid", 64)
	local pid = pidraw and tonumber(string.match(pidraw, "%d+"))
	if pid and pid > 0 then
		os.execute("kill -TERM -" .. pid .. " 2>/dev/null; sleep 1; kill -KILL -" .. pid .. " 2>/dev/null")
	end
	write_file(st.DIR .. "/cancelled", "1")
	ok()
end

function api_install_clean()
	if not need_token() then return end
	if install_alive() then fail("ERR_BUSY") return end
	local st = read_install_state()
	if st.DIR then sh_ok("rm -rf " .. shellquote(st.DIR)) end
	pcall(fs.unlink, INST_STATE)
	ok()
end

-- ---------------------------------------------------------------------------
-- about / disk information
-- ---------------------------------------------------------------------------

local function detect_emmc()
	local dev
	for i = 0, 9 do
		if fs.access("/dev/mmcblk" .. i .. "boot0") then
			dev = "/dev/mmcblk" .. i
			break
		end
	end
	if not dev then return nil end
	local out = capture("mmc extcsd read " .. shellquote(dev) .. " 2>/dev/null")
	if not string.match(out, "PRE_EOL_INFO") then return nil end
	local function hexfield(pat)
		return tonumber(string.match(out, pat) or "0", 16) or 0
	end
	local a = hexfield("TYP_A[^:]*:%s*0x(%x+)")
	local b = hexfield("TYP_B[^:]*:%s*0x(%x+)")
	local eol = hexfield("PRE_EOL_INFO[^:]*:%s*0x(%x+)")
	local sec = hexfield("SEC_COUNT[^:]*:%s*0x(%x+)")
	if a == 0 and b == 0 and eol == 0 then return nil end
	local blk = string.match(dev, "mmcblk%d+") or "mmcblk1"
	local model = string.gsub(read_file("/sys/block/" .. blk .. "/device/name", 256) or "", "%s+$", "")
	local date = string.gsub(read_file("/sys/block/" .. blk .. "/device/date", 256) or "", "%s+$", "")
	return {
		name = string.match(dev, "mmcblk(%d)") or "0",
		model = model,
		date = date,
		life_a = math.max(0, 100 - a * 10),
		life_b = math.max(0, 100 - b * 10),
		eol = eol,
		size = sec * 512,
		size_fmt = fmt_size(sec * 512)
	}
end

local function diskstats_of(dev)
	local out = capture("grep ' " .. dev .. " ' /proc/diskstats 2>/dev/null")
	if out == "" then return 0, 0 end
	local reads, writes = 0, 0
	local idx = 0
	for w in string.gmatch(out, "%S+") do
		idx = idx + 1
		if idx == 4 then reads = tonumber(w) or 0 end
		if idx == 8 then writes = tonumber(w) or 0 end
	end
	return reads, writes
end

local function disk_power_state(dev)
	local out = capture("hdparm -C " .. shellquote("/dev/" .. dev) .. " 2>&1")
	if string.match(out, "standby") then return "standby" end
	if string.match(out, "active/idle") then return "idle" end
	if string.match(out, "SG_IO") or string.match(out, "Unknown") then return "unsupported" end
	return "unknown"
end

function api_disk_status()
	if not need_token() then return end
	local disks = {}
	local out = capture("ls /sys/block/ 2>/dev/null")
	for d in string.gmatch(out, "([^\n]+)") do
		if string.match(d, "^sd[a-z]+$") then
			local rot = string.gsub(read_file("/sys/block/" .. d .. "/queue/rotational", 16) or "", "%s+$", "")
			local size = tonumber(read_file("/sys/block/" .. d .. "/size", 32) or "0") or 0
			local rem = string.gsub(read_file("/sys/block/" .. d .. "/removable", 16) or "0", "%s+$", "")
			local state = disk_power_state(d)
			local reads, writes = diskstats_of(d)
			local ioerr = tonumber(read_file("/sys/block/" .. d .. "/device/ioerr_cnt", 32) or "0") or 0
			if rem == "1" then
				disks[#disks + 1] = { name = d, state = state, reads = reads, writes = writes, type = "usb", ioerr = ioerr }
			elseif rot == "1" and size >= 209715200 and state ~= "unsupported" then
				disks[#disks + 1] = { name = d, state = state, reads = reads, writes = writes, type = "hdd", ioerr = ioerr }
			end
		end
	end
	json_out({ disks = disks, emmc = detect_emmc() })
end

function api_disk_info()
	if not need_token() then return end
	local disk = http.formvalue("disk") or ""
	if disk == "emmc" then
		local em = detect_emmc()
		if not em then json_out({ ok = false }) return end
		local fl = string.match(capture("grep mmcblk " .. shellquote("/proc/mounts") .. " 2>/dev/null | head -1"), "^%S+%s+(%S+)%s+(%S+)")
		em.mount = fl or ""
		json_out({ ok = true, disk = "emmc", emmc = em })
		return
	end
	if not string.match(disk, "^sd[a-z]+$") then fail("ERR_PATH") return end
	local dev = "/dev/" .. disk
	local state = disk_power_state(disk)
	local total, used, avail = df_for(dev .. "1")
	local reads, writes = diskstats_of(disk)
	local model = string.gsub(read_file("/sys/block/" .. disk .. "/device/model", 256) or "", "%s+$", "")
	local vendor = string.gsub(read_file("/sys/block/" .. disk .. "/device/vendor", 256) or "", "%s+$", "")
	local firmware = string.gsub(read_file("/sys/block/" .. disk .. "/device/rev", 256) or "", "%s+$", "")
	local capacity = (tonumber(read_file("/sys/block/" .. disk .. "/size", 32) or "0") or 0) * 512
	local serial, rotation, health, hours, cycles, temp = "", "", "", 0, 0, 0
	local sm = capture("smartctl -a " .. shellquote(dev) .. " 2>&1")
	if sm ~= "" then
		model = string.match(sm, "Device Model:%s*(.-)\n") or model
		serial = string.match(sm, "Serial Number:%s*(.-)\n") or ""
		firmware = string.match(sm, "Firmware Version:%s*(.-)\n") or firmware
		rotation = string.match(sm, "Rotation Rate:%s*(.-)\n") or ""
		health = string.match(sm, "result:%s*(%S+)") or ""
		local cap = string.match(sm, "User Capacity:%s*([%d,]+) bytes")
		if cap then capacity = tonumber(string.gsub(cap, ",", "")) or capacity end
		local function ar(k)
			local l = string.match(sm, k .. "[^\n]*")
			if l then return tonumber(string.match(l, "%-%s+(%d+)")) or 0 end
			return 0
		end
		hours = ar("Power_On_Hours")
		cycles = ar("Power_Cycle_Count")
		temp = ar("Temperature_Celsius")
	end
	local ioerr = tonumber(read_file("/sys/block/" .. disk .. "/device/ioerr_cnt", 32) or "0") or 0
	local rem = string.gsub(read_file("/sys/block/" .. disk .. "/removable", 16) or "0", "%s+$", "")
	json_out({
		ok = true, disk = disk, state = state, type = (rem == "1") and "usb" or "hdd",
		total = total, used = used, available = avail,
		total_fmt = fmt_size(total), used_fmt = fmt_size(used), available_fmt = fmt_size(avail),
		reads = reads, writes = writes,
		model = model, vendor = vendor, serial = serial, firmware = firmware,
		capacity = capacity, capacity_fmt = fmt_size(capacity),
		rotation = rotation, health = health, hours = hours, cycles = cycles, temp = temp,
		ioerr = ioerr, emmc = detect_emmc()
	})
end

function api_about()
	if not need_token() then return end
	local ver = ""
	local raw = read_file("/usr/lib/opkg/info/luci-app-fileassistant.control", 4096)
	if raw then
		ver = string.match(raw, "Version:%s*([^\n\r]+)") or ""
		ver = string.gsub(ver, "^%s+", "")
		ver = string.gsub(ver, "%s+$", "")
	end
	if ver == "" then ver = APP_VERSION end
	local caps = install_caps()
	json_out({
		name = "luci-app-fileassistant",
		version = ver,
		release = caps.release,
		ipk = caps.ipk,
		apk = caps.apk,
		era = caps.era,
		url = "https://github.com/Arthur97172/luci-app-fileassistant"
	})
end
