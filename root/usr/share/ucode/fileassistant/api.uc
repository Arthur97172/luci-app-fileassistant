// luci-app-fileassistant - backend
//
// File assistant API and installer API for the LuCI File Assistant page.
// This file is loaded by the dispatcher through the wildcard menu.d entry
// "admin/system/fileassistant/api/*" as a plain module (it must return its
// exports instead of using `export`), and every call arrives through the
// single `api` function below with the endpoint name as first request
// argument.
//
// The routes are not covered by LuCI's automatic POST protection, so every
// endpoint validates its CSRF token manually against the dispatcher session
// token.

import * as fs from 'fs';

const APP_VERSION = '2.0.0';
const SETTINGS_FILE = '/etc/fileassistant.json';

const STATE_ROOT = '/tmp/fileassistant';
const SESS_ROOT = STATE_ROOT + '/sess';
const INST_ROOT = STATE_ROOT + '/inst';
const ZT_ROOT = STATE_ROOT + '/zt';
const DL_ROOT = STATE_ROOT + '/dl';
const INST_STATE = INST_ROOT + '/state';

const MAX_UPLOAD = 8 * 1024 * 1024 * 1024;
const MAX_INSTALL = 512 * 1024 * 1024;
const MAX_EDIT = 96 * 1024;
const MAX_LIST = 5000;
const MAX_SEARCH = 500;
const SEARCH_DEPTH = 12;

// ---------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------

function json_out(t) {
	if (http.eoh)
		return;

	http.prepare_content('application/json');
	http.write(sprintf('%J', t ?? {}));
}

function fail(code, extra) {
	let t = { error: code, code: code };

	if (extra)
		for (let k, v in extra)
			t[k] = v;

	json_out(t);
}

function ok(extra) {
	let t = { ok: true };

	if (extra)
		for (let k, v in extra)
			t[k] = v;

	json_out(t);
	return t;
}

// formvalue() may yield an array for repeated fields.
function formvalue(name) {
	let v = http.formvalue(name);

	if (v == null)
		return '';

	if (type(v) == 'array')
		v = v[0];

	if (v == null)
		return '';

	return '' + v;
}

function need_token() {
	let supplied = formvalue('token');
	let expected = ctx?.authtoken ?? '';

	if (supplied == '' || expected == '' || supplied != expected) {
		fail('ERR_TOKEN');
		return false;
	}

	return true;
}

function tonum(v, def) {
	if (type(v) == 'int')
		return v;

	if (type(v) == 'double')
		return (v == v) ? v : def;

	if (type(v) == 'string' && v != '') {
		let n = +v;

		if (type(n) == 'int')
			return n;

		if (type(n) == 'double' && n == n)
			return n;
	}

	return def;
}

function has_control(s) {
	for (let i = 0; i < length(s); i++) {
		let c = ord(s, i);

		if (c < 32 || c == 127)
			return true;
	}

	return false;
}

// Absolute path validation. Rejects control characters, backslashes and
// "."/".." segments; collapses repeated slashes; returns null if invalid.
function clean_path(p) {
	if (p == null || p == '')
		return '/';

	if (type(p) != 'string')
		return null;

	if (length(p) > 1024)
		return null;

	if (has_control(p) || index(p, '\\') >= 0)
		return null;

	p = replace(p, /\/+/g, '/');

	if (substr(p, 0, 1) != '/')
		p = '/' + p;

	for (let seg in split(p, '/'))
		if (seg == '.' || seg == '..')
			return null;

	if (length(p) > 1)
		p = replace(p, /\/+$/g, '');

	return p;
}

// A single path component (file name): no separators, no ".", "..", no
// control characters, bounded length.
function clean_name(n) {
	if (n == null || n == '' || length(n) > 200)
		return null;

	if (n == '.' || n == '..' || has_control(n))
		return null;

	if (index(n, '/') >= 0 || index(n, '\\') >= 0)
		return null;

	return n;
}

function basename(p) {
	let m = match(p, /([^\/]+)$/);
	return m ? m[1] : p;
}

function parent_of(p) {
	let m = match(p, /^(.*)\/[^\/]*$/);

	if (!m || m[1] == '')
		return '/';

	return m[1];
}

function is_dir(st) {
	return st != null && (st.type == 'directory' || st.type == 'dir');
}

function is_dir_path(p) {
	return is_dir(fs.stat(p));
}

function clean_mode(m) {
	if (m == null || m == '')
		return null;

	return match(m, /^[0-7]{3,4}$/) ? m : null;
}

function shellquote(s) {
	s = (s == null) ? '' : '' + s;
	return "'" + replace(s, /'/g, "'\\''") + "'";
}

// Run a command, return true when its exit status is 0.
function sh_ok(cmd) {
	return system('(' + cmd + ') >/dev/null 2>&1') == 0;
}

// Run a command and capture stdout (stderr discarded).
function capture(cmd) {
	let f = fs.popen(cmd + ' 2>/dev/null', 'r');

	if (!f)
		return '';

	let chunks = [];

	try {
		while (true) {
			let chunk = f.read(4096);

			if (chunk == null || chunk == '')
				break;

			push(chunks, chunk);
		}
	}
	catch (e) {}

	f.close();

	return join('', chunks);
}

function command_exists(name) {
	return capture('command -v ' + name) != '';
}

function fmt_size(n) {
	n = tonum(n, 0);

	if (n < 1024)
		return sprintf('%d B', n);

	if (n < 1048576)
		return sprintf('%.1f KB', n / 1024.0);

	if (n < 1073741824)
		return sprintf('%.1f MB', n / 1048576.0);

	return sprintf('%.2f GB', n / 1073741824.0);
}

function hexrand(nbytes) {
	let f = fs.open('/dev/urandom', 'r');

	if (f) {
		let b = null;

		try { b = f.read(nbytes); } catch (e) {}
		f.close();

		if (b != null && length(b) == nbytes)
			return hexenc(b);
	}

	let seed = sprintf('%x%x', time(), time() + 0x5f3759df);

	while (length(seed) < nbytes * 2)
		seed += sprintf('%x', length(seed) + time());

	return substr(hexenc(seed), 0, nbytes * 2);
}

function mkdir_p(p) {
	if (fs.access(p))
		return true;

	let cur = '';

	for (let seg in split(p, '/')) {
		if (seg == '')
			continue;

		cur = cur + '/' + seg;

		if (!fs.access(cur))
			try { fs.mkdir(cur); } catch (e) {}
	}

	return fs.access(p) != null;
}

// Insert _N before the extension so archives and installers keep a working
// suffix: report.pdf -> report_1.pdf
function dedupe_name(dir, name) {
	let target = dir + '/' + name;

	if (!fs.access(target))
		return name;

	let m = match(name, /^(.*)(\.[^.]+)$/);
	let base = m ? m[1] : name;
	let ext = m ? m[2] : '';
	let i = 1;

	while (true) {
		let candidate = base + '_' + i + ext;

		if (!fs.access(dir + '/' + candidate))
			return candidate;

		i++;
	}
}

function read_file(p, max) {
	let f = fs.open(p, 'r');

	if (!f)
		return null;

	let data = null;

	try { data = f.read(max ?? 1048576); } catch (e) {}
	f.close();

	return data;
}

function write_file(p, data) {
	let f = fs.open(p, 'w');

	if (!f)
		return false;

	let okw = false;

	try { okw = (f.write(data) != null); } catch (e) {}
	f.close();

	return okw;
}

function current_install_dir() {
	let raw = read_file(INST_STATE, 4096);

	if (raw == null)
		return null;

	let m = match(raw, /^DIR=([^\n]*)/);

	return m ? m[1] : null;
}

function prune_old() {
	try {
		let now = time();

		let sweep = (dir, max_age) => {
			if (!fs.access(dir))
				return;

			let names = fs.lsdir(dir);

			if (names == null)
				return;

			for (let f in names) {
				let fp = dir + '/' + f;
				let st = fs.lstat(fp);

				if (st && (now - tonum(st.mtime, 0)) > max_age) {
					if (st.type == 'directory' || st.type == 'dir')
						sh_ok('rm -rf ' + shellquote(fp));
					else
						try { fs.unlink(fp); } catch (e) {}
				}
			}
		};

		sweep(SESS_ROOT, 7200);
		sweep(DL_ROOT, 3600);

		let cur = current_install_dir();

		if (fs.access(INST_ROOT)) {
			let names = fs.lsdir(INST_ROOT);

			if (names != null)
				for (let f in names) {
					if (f == 'state')
						continue;

					let fp = INST_ROOT + '/' + f;
					let st = fs.lstat(fp);

					if (st && (st.type == 'directory' || st.type == 'dir') &&
					    fp != cur && (now - tonum(st.mtime, 0)) > 21600)
						sh_ok('rm -rf ' + shellquote(fp));
				}
		}
	}
	catch (e) {}
}

// ---------------------------------------------------------------------------
// settings
// ---------------------------------------------------------------------------

const SETTINGS_DEFAULTS = {
	home: '/',
	showHidden: false,
	jump: true,
	view: 'list',
	sortBy: 'name',
	sortDesc: false
};

function parse_settings_raw(raw) {
	let t = {};

	if (raw != null && raw != '') {
		try {
			let parsed = json(raw);

			if (type(parsed) == 'object')
				return parsed;
		}
		catch (e) {}

		let m = match(raw, /"home"\s*:\s*"([^"]*)"/);
		if (m) t.home = m[1];

		m = match(raw, /"view"\s*:\s*"([^"]*)"/);
		if (m) t.view = m[1];

		m = match(raw, /"sortBy"\s*:\s*"([^"]*)"/);
		if (m) t.sortBy = m[1];

		t.showHidden = match(raw, /"showHidden"\s*:\s*true/) != null;
		t.jump = match(raw, /"jump"\s*:\s*true/) != null;
		t.sortDesc = match(raw, /"sortDesc"\s*:\s*true/) != null;
	}

	return t;
}

function load_settings() {
	let t = {};

	for (let k, v in SETTINGS_DEFAULTS)
		t[k] = v;

	let raw = read_file(SETTINGS_FILE, 65536);

	if (raw != null && raw != '') {
		let parsed = parse_settings_raw(raw);

		for (let k, v in parsed)
			if (k != 'home' || type(v) == 'string')
				t[k] = v;
	}

	if (type(t.home) != 'string' || !fs.access(t.home) || !is_dir_path(t.home))
		t.home = '/';

	if (t.view != 'list' && t.view != 'grid')
		t.view = 'list';

	if (t.sortBy != 'name' && t.sortBy != 'size' && t.sortBy != 'mtime')
		t.sortBy = 'name';

	t.showHidden = (t.showHidden === true);
	t.jump = (t.jump === true);
	t.sortDesc = (t.sortDesc === true);

	return t;
}

function save_settings(t) {
	return write_file(SETTINGS_FILE, sprintf('%J', t));
}

function api_settings() {
	let method = http.getenv('REQUEST_METHOD');

	if (method == 'POST') {
		if (!need_token())
			return;

		let body = http.content() ?? '';
		let inp = null;

		if (body != '') {
			try {
				let parsed = json(body);

				if (type(parsed) == 'object')
					inp = parsed;
			}
			catch (e) {}
		}

		if (inp == null) {
			fail('ERR_DATA');
			return;
		}

		let out = load_settings();

		if (inp.home != null) {
			let h = clean_path(inp.home);

			if (h && fs.access(h) && is_dir_path(h)) {
				out.home = h;
			}
			else {
				fail('ERR_NOT_DIR');
				return;
			}
		}

		if (type(inp.showHidden) == 'bool') out.showHidden = inp.showHidden;
		if (type(inp.jump) == 'bool') out.jump = inp.jump;
		if (type(inp.sortDesc) == 'bool') out.sortDesc = inp.sortDesc;

		if (type(inp.view) == 'string' && (inp.view == 'list' || inp.view == 'grid'))
			out.view = inp.view;

		if (type(inp.sortBy) == 'string' && match(inp.sortBy, /^[A-Za-z0-9_-]+$/) && length(inp.sortBy) <= 16)
			out.sortBy = inp.sortBy;

		if (!save_settings(out)) {
			fail('ERR_WRITE');
			return;
		}

		ok({ settings: out });
	}
	else {
		json_out({ settings: load_settings() });
	}
}

// ---------------------------------------------------------------------------
// listing / stat / search
// ---------------------------------------------------------------------------

function icon_for(name) {
	let m = match(name, /\.([^.]+)$/);
	let ext = m ? lc(m[1]) : '';

	if (match(ext, /^(png|jpg|jpeg|gif|webp|svg|bmp|ico|heic|avif)$/))
		return 'image';

	if (match(ext, /^(mp4|mkv|avi|mov|flv|wmv|ts|webm|m4v|mpg|mpeg)$/))
		return 'video';

	if (match(ext, /^(mp3|wav|flac|aac|ogg|m4a|opus|ape|wma)$/))
		return 'audio';

	if (match(ext, /^(zip|rar|7z|tar|gz|bz2|xz|tgz|txz|zst)$/))
		return 'archive';

	if (match(ext, /^(txt|log|md|conf|cfg|ini|sh|py|lua|js|json|html|htm|css|xml|yaml|yml|uci)$/))
		return 'text';

	if (ext == 'pdf')
		return 'pdf';

	if (match(ext, /^(ipk|apk)$/))
		return 'package';

	return 'file';
}

function fmt_time(t) {
	let lt = localtime(t ?? 0);

	if (!lt)
		return '';

	return sprintf('%04d-%02d-%02d %02d:%02d',
		lt.year, lt.mon, lt.mday, lt.hour, lt.min);
}

function fmt_time_sec(t) {
	let lt = localtime(t ?? 0);

	if (!lt)
		return '';

	return sprintf('%04d-%02d-%02d %02d:%02d:%02d',
		lt.year, lt.mon, lt.mday, lt.hour, lt.min, lt.sec);
}

function mode_string(st) {
	let p = st?.perm;

	if (type(p) != 'object')
		return '';

	return (p.user_read ? 'r' : '-') + (p.user_write ? 'w' : '-') + (p.user_exec ? 'x' : '-') +
	       (p.group_read ? 'r' : '-') + (p.group_write ? 'w' : '-') + (p.group_exec ? 'x' : '-') +
	       (p.other_read ? 'r' : '-') + (p.other_write ? 'w' : '-') + (p.other_exec ? 'x' : '-');
}

function list_dir(p) {
	let entries = [];
	let truncated = false;
	let names = fs.lsdir(p);

	if (names == null)
		return [ entries, false, false ];

	for (let f in names) {
		if (length(entries) >= MAX_LIST) {
			truncated = true;
			break;
		}

		let fp = p + '/' + f;
		let lst = fs.lstat(fp);

		if (lst == null)
			continue;

		let islink = (lst.type == 'link');
		let st = islink ? fs.stat(fp) : lst;

		if (st == null)
			st = lst;

		let d = is_dir(st);
		let mtime = tonum(lst.mtime, null);

		if (mtime == null)
			mtime = tonum(st.mtime, 0);

		let mode = tonum(lst.mode, null);

		if (mode == null)
			mode = tonum(st.mode, 0);

		let entry = {
			name: f,
			type: d ? 'dir' : 'file',
			size: d ? 0 : tonum(st.size, 0),
			size_fmt: d ? '' : fmt_size(st.size),
			mtime: mtime,
			mtime_fmt: fmt_time(mtime),
			mode: sprintf('%04o', mode),
			icon: d ? 'folder' : icon_for(f)
		};

		if (islink)
			entry.link = true;

		push(entries, entry);
	}

	sort(entries, (a, b) => {
		if (a.type != b.type)
			return (a.type == 'dir') ? -1 : 1;

		let an = lc(a.name), bn = lc(b.name);

		return (an < bn) ? -1 : ((an > bn) ? 1 : 0);
	});

	return [ entries, true, truncated ];
}

function api_list() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }
	if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }
	if (!is_dir_path(p)) { fail('ERR_NOT_DIR'); return; }

	let res = list_dir(p);

	if (!res[1]) { fail('ERR_READ'); return; }

	let out = {
		path: p,
		entries: res[0]
	};

	if (p != '/')
		out.parent = parent_of(p);

	if (res[2])
		out.truncated = true;

	json_out(out);
}

function df_for(p) {
	let out = capture('df -P ' + shellquote(p));

	for (let line in split(out, '\n')) {
		let m = match(line, /^\S+\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)/);

		if (m)
			return [ tonum(m[1], 0) * 1024, tonum(m[2], 0) * 1024, tonum(m[3], 0) * 1024 ];
	}

	return [ 0, 0, 0 ];
}

function api_stat() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path')) ?? '/';

	if (!fs.access(p))
		p = '/';

	let df = df_for(p);
	let total = df[0], used = df[1], avail = df[2];
	let percent = 0;

	if (total > 0)
		percent = int(used * 1000.0 / total) / 10.0;

	json_out({
		path: p,
		total: total, used: used, available: avail, percent: percent,
		total_fmt: fmt_size(total), used_fmt: fmt_size(used),
		available_fmt: fmt_size(avail)
	});
}

function api_search() {
	if (!need_token())
		return;

	let q = formvalue('q');
	let p = clean_path(formvalue('path')) ?? '/';

	if (q == '' || length(q) > 128) {
		json_out({ results: [] });
		return;
	}

	let results = [];
	let count = 0;
	let deadline = time() + 8;
	let skip = {
		'/proc': true, '/sys': true, '/dev': true,
		'/tmp/.trash': true, '/overlay/upper/tmp/.trash': true
	};

	let walk = null;

	walk = (dir, depth) => {
		if (count >= MAX_SEARCH || depth > SEARCH_DEPTH || time() > deadline)
			return;

		let names = fs.lsdir(dir);

		if (names == null)
			return;

		for (let f in names) {
			let fp = dir + '/' + f;

			if (skip[fp])
				continue;

			let lst = fs.lstat(fp);

			if (lst == null)
				continue;

			let islink = (lst.type == 'link');
			let st = islink ? fs.stat(fp) : lst;

			if (st == null)
				st = lst;

			let d = is_dir(st);

			if (index(lc(f), lc(q)) >= 0) {
				let entry = {
					name: f,
					path: fp,
					type: d ? 'dir' : 'file',
					size_fmt: d ? '' : fmt_size(st.size),
					icon: d ? 'folder' : icon_for(f)
				};

				if (islink)
					entry.link = true;

				push(results, entry);
				count++;

				if (count >= MAX_SEARCH)
					return;
			}

			if (d && !islink) {
				walk(fp, depth + 1);

				if (count >= MAX_SEARCH || time() > deadline)
					return;
			}
		}
	};

	walk(p, 0);

	let out = { results: results, query: q };

	if (count >= MAX_SEARCH)
		out.truncated = true;

	json_out(out);
}

function api_dirsize() {
	if (!need_token())
		return;

	let raw = formvalue('paths');
	let sizes = {};
	let LIMIT = 5 * 1024 * 1024 * 1024;
	let deadline = time() + 6;

	let calc = null;

	calc = (dir, depth) => {
		if (depth > 10 || time() > deadline)
			return 0;

		let names = fs.lsdir(dir);

		if (names == null)
			return 0;

		let sum = 0, n = 0;

		for (let f in names) {
			let fp = dir + '/' + f;
			let st = fs.stat(fp);

			if (st != null) {
				if (is_dir(st))
					sum += calc(fp, depth + 1);
				else
					sum += tonum(st.size, 0);

				if (sum > LIMIT || time() > deadline)
					break;
			}

			n++;

			if (n > 2000)
				break;
		}

		return sum;
	};

	let n = 0;

	for (let line in split(raw, '\n')) {
		if (line == '')
			continue;

		n++;

		if (n > 500)
			break;

		let p = clean_path(line);

		if (!p)
			continue;

		let st = fs.stat(p);

		if (st != null)
			sizes[p] = is_dir(st) ? calc(p, 0) : tonum(st.size, 0);
		else
			sizes[p] = -1;
	}

	json_out({ sizes: sizes });
}

function api_info() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let lst = fs.lstat(p);

	if (lst == null) { fail('ERR_NOTFOUND'); return; }

	let islink = (lst.type == 'link');
	let st = islink ? fs.stat(p) : lst;

	if (st == null)
		st = lst;

	let d = is_dir(st);
	let out = {
		name: basename(p),
		path: p,
		type: d ? 'dir' : 'file',
		size: d ? '' : fmt_size(st.size),
		size_raw: d ? 0 : tonum(st.size, 0),
		mtime: fmt_time_sec(st.mtime),
		mtime_raw: tonum(st.mtime, 0),
		mode: sprintf('%04o', tonum(st.mode, 0)),
		mode_raw: mode_string(st),
		uid: st.uid, gid: st.gid
	};

	if (islink) {
		out.link = true;

		let target = fs.readlink(p);

		if (target != null)
			out.target = target;
	}

	json_out(out);
}

// ---------------------------------------------------------------------------
// download / preview / batch archive
// ---------------------------------------------------------------------------

const MIME_TYPES = {
	jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', gif: 'image/gif',
	webp: 'image/webp', bmp: 'image/bmp', svg: 'image/svg+xml', ico: 'image/x-icon',
	avif: 'image/avif',
	mp4: 'video/mp4', webm: 'video/webm', mov: 'video/quicktime', mkv: 'video/x-matroska',
	ts: 'video/mp2t', avi: 'video/x-msvideo', m4v: 'video/mp4',
	mp3: 'audio/mpeg', wav: 'audio/wav', flac: 'audio/flac', aac: 'audio/aac',
	ogg: 'audio/ogg', m4a: 'audio/mp4', opus: 'audio/ogg',
	pdf: 'application/pdf', txt: 'text/plain; charset=utf-8',
	log: 'text/plain; charset=utf-8', md: 'text/plain; charset=utf-8',
	json: 'application/json'
};

// Content-Disposition: ASCII fallback plus RFC5987 UTF-8 form.
function cd_filename(name) {
	let ascii = replace(name, /[^A-Za-z0-9._~ -]/g, '_');

	if (ascii == '')
		ascii = 'download';

	let esc = replace(name, /[^A-Za-z0-9._~-]/g, (c) => sprintf('%%%02X', ord(c, 0)));

	return 'filename="' + ascii + '"; filename*=UTF-8\'\'' + esc;
}

function serve_file(p, st, ctype, name, inline) {
	let f = fs.open(p, 'r');

	if (!f) {
		fail('ERR_READ');
		return;
	}

	let size = tonum(st?.size, 0);
	let start_pos = 0, end_pos = size - 1, partial = false;
	let range = http.getenv('HTTP_RANGE');

	if (range) {
		let m = match(range, /^bytes=([0-9]*)-([0-9]*)$/);

		if (m) {
			if (m[1] != '')
				start_pos = tonum(m[1], 0);

			end_pos = (m[2] != '') ? tonum(m[2], size - 1) : (size - 1);

			if (start_pos <= end_pos && start_pos < size) {
				if (end_pos >= size)
					end_pos = size - 1;

				partial = true;
			}
		}
	}

	if (partial)
		http.status(206, 'Partial Content');

	http.header('Content-Type', ctype ?? 'application/octet-stream');
	http.header('Accept-Ranges', 'bytes');
	http.header('Cache-Control', 'no-store');
	http.header('X-Content-Type-Options', 'nosniff');

	if (inline)
		http.header('Content-Security-Policy', 'sandbox');

	http.header('Content-Disposition',
		(inline ? 'inline; ' : 'attachment; ') + cd_filename(name));

	if (partial) {
		let len = end_pos - start_pos + 1;

		http.header('Content-Range', sprintf('bytes %d-%d/%d', start_pos, end_pos, size));
		http.header('Content-Length', '' + len);

		f.seek(start_pos, 'set');

		let remain = len;

		while (remain > 0) {
			let chunk = f.read(min(262144, remain));

			if (chunk == null || chunk == '')
				break;

			http.write(chunk);
			remain -= length(chunk);
		}
	}
	else {
		http.header('Content-Length', '' + size);

		while (true) {
			let chunk = f.read(262144);

			if (chunk == null || chunk == '')
				break;

			http.write(chunk);
		}
	}

	f.close();
}

function api_download() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let st = fs.stat(p);

	if (st == null) { fail('ERR_NOTFOUND'); return; }
	if (is_dir(st)) { fail('ERR_NOT_FILE'); return; }

	serve_file(p, st, 'application/octet-stream', basename(p), false);
}

function api_raw() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let st = fs.stat(p);

	if (st == null) { fail('ERR_NOTFOUND'); return; }
	if (is_dir(st)) { fail('ERR_NOT_FILE'); return; }

	let m = match(p, /\.([A-Za-z0-9]+)$/);
	let ext = m ? lc(m[1]) : '';
	let ctype = MIME_TYPES[ext] ?? 'application/octet-stream';

	serve_file(p, st, ctype, basename(p), true);
}

// Batch download: selected items share one directory (the listing the user
// selected them in), so tar can be run with -C <dir> and plain names.
function api_zipdl() {
	if (!need_token())
		return;

	let raw = formvalue('paths');
	let list = [];

	for (let line in split(raw, '\n')) {
		if (line == '')
			continue;

		if (length(list) >= 200)
			break;

		let p = clean_path(line);

		if (p && p != '/' && fs.access(p))
			push(list, p);
	}

	if (length(list) == 0) { fail('ERR_PATH'); return; }

	let dir = parent_of(list[0]);

	for (let p in list)
		if (parent_of(p) != dir) {
			fail('ERR_SAME_DIR');
			return;
		}

	if (!mkdir_p(DL_ROOT)) { fail('ERR_WRITE'); return; }

	let out = DL_ROOT + '/dl-' + hexrand(8) + '.tar.gz';
	let args = [];

	for (let p in list)
		push(args, shellquote('./' + basename(p)));

	let cmd = 'cd ' + shellquote(dir) + ' && tar czf ' + shellquote(out) + ' ' + join(' ', args);

	if (!sh_ok(cmd)) {
		try { fs.unlink(out); } catch (e) {}
		fail('ERR_ARCHIVE');
		return;
	}

	let st = fs.stat(out);
	let lt = localtime(time());
	let name = sprintf('files-%04d%02d%02d-%02d%02d%02d.tar.gz',
		lt.year, lt.mon, lt.mday, lt.hour, lt.min, lt.sec);

	serve_file(out, st, 'application/gzip', name, false);
	try { fs.unlink(out); } catch (e) {}
}

// ---------------------------------------------------------------------------
// text files
// ---------------------------------------------------------------------------

function api_readfile() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let st = fs.stat(p);

	if (st == null || is_dir(st)) { fail('ERR_NOT_FILE'); return; }

	let f = fs.open(p, 'r');

	if (!f) { fail('ERR_READ'); return; }

	let content = null;

	try { content = f.read(524289); } catch (e) {}
	f.close();

	if (content == null)
		content = '';

	if (length(content) > 524288) { fail('ERR_TOO_LARGE'); return; }
	if (index(content, '\x00') >= 0) { fail('ERR_BINARY'); return; }

	json_out({ content: content, size: length(content) });
}

function api_writefile() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let content = http.content() ?? '';

	if (length(content) > MAX_EDIT) { fail('ERR_TOO_LARGE'); return; }

	let st = fs.stat(p);

	if (st != null && is_dir(st)) { fail('ERR_NOT_FILE'); return; }

	if (!write_file(p, content)) { fail('ERR_WRITE'); return; }

	ok({ size: length(content) });
}

// ---------------------------------------------------------------------------
// basic file operations
// ---------------------------------------------------------------------------

function chmod_path(p, mode) {
	return sh_ok('chmod ' + mode + ' ' + shellquote(p));
}

function api_mkdir() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let name = clean_name(formvalue('name'));
	let mode = clean_mode(formvalue('mode'));

	if (!p || !name) { fail('ERR_NAME'); return; }

	let target = p + '/' + name;

	if (fs.access(target)) { fail('ERR_EXISTS'); return; }
	if (!is_dir_path(p)) { fail('ERR_NOT_DIR'); return; }

	let made = false;

	try { made = (fs.mkdir(target) != null); } catch (e) {}

	if (!made) { fail('ERR_WRITE'); return; }

	if (mode && !chmod_path(target, mode)) { fail('ERR_CHMOD'); return; }

	ok({ path: target });
}

function api_mkfile() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let name = clean_name(formvalue('name'));
	let mode = clean_mode(formvalue('mode'));

	if (!p || !name) { fail('ERR_NAME'); return; }

	let target = p + '/' + name;

	if (fs.access(target)) { fail('ERR_EXISTS'); return; }
	if (!is_dir_path(p)) { fail('ERR_NOT_DIR'); return; }
	if (!write_file(target, '')) { fail('ERR_WRITE'); return; }

	if (mode && !chmod_path(target, mode)) { fail('ERR_CHMOD'); return; }

	ok({ path: target });
}

function api_chmod() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let mode = clean_mode(formvalue('mode'));

	if (!p || !mode) { fail('ERR_CHMOD'); return; }
	if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }
	if (!chmod_path(p, mode)) { fail('ERR_CHMOD'); return; }

	ok();
}

function api_rename() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let new_name = clean_name(formvalue('new'));

	if (!p || !new_name || p == '/') { fail('ERR_NAME'); return; }
	if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }

	let target = parent_of(p) + '/' + new_name;

	if (target == p) { ok({ path: p }); return; }
	if (fs.access(target)) { fail('ERR_EXISTS'); return; }

	if (!fs.rename(p, target) && !sh_ok('mv ' + shellquote(p) + ' ' + shellquote(target))) {
		fail('ERR_WRITE');
		return;
	}

	ok({ path: target, name: new_name });
}

function inside_of(child, parent) {
	if (parent == '/')
		return child != '/';

	return child == parent || substr(child, 0, length(parent) + 1) == parent + '/';
}

function api_copy() {
	if (!need_token())
		return;

	let src = clean_path(formvalue('src'));
	let dest = clean_path(formvalue('dest'));

	if (!src || !dest || src == '/') { fail('ERR_PATH'); return; }
	if (!fs.access(src)) { fail('ERR_NOTFOUND'); return; }
	if (fs.access(dest)) { fail('ERR_EXISTS'); return; }
	if (!is_dir_path(parent_of(dest))) { fail('ERR_NOT_DIR'); return; }
	if (inside_of(dest, src)) { fail('ERR_SELF'); return; }

	if (!sh_ok('cp -a ' + shellquote(src) + ' ' + shellquote(dest))) {
		fail('ERR_WRITE');
		return;
	}

	ok({ to: dest });
}

function api_move() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let dest = clean_path(formvalue('dest'));

	if (!p || !dest || p == '/') { fail('ERR_PATH'); return; }
	if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }
	if (!is_dir_path(dest)) { fail('ERR_NOT_DIR'); return; }

	let target = dest + '/' + basename(p);

	if (target == p) { ok({ to: target }); return; }
	if (inside_of(dest, p)) { fail('ERR_SELF'); return; }
	if (fs.access(target)) { fail('ERR_EXISTS'); return; }

	if (!sh_ok('mv ' + shellquote(p) + ' ' + shellquote(target))) {
		fail('ERR_WRITE');
		return;
	}

	ok({ to: target });
}

function api_symlink() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let name = clean_name(formvalue('name'));

	if (!p || !name || p == '/') { fail('ERR_NAME'); return; }
	if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }

	let target = parent_of(p) + '/' + name;

	if (fs.access(target)) { fail('ERR_EXISTS'); return; }

	if (!sh_ok('ln -s ' + shellquote(p) + ' ' + shellquote(target))) {
		fail('ERR_WRITE');
		return;
	}

	ok({ path: target });
}

// ---------------------------------------------------------------------------
// trash (recycle bin)
// ---------------------------------------------------------------------------

function fs_mount_root(p) {
	let out = capture('df -P ' + shellquote(p) + ' | awk \'NR==2{print $NF}\'');

	out = trim(out);

	if (out != '')
		return out;

	return '/';
}

function trash_root_of(p) {
	let m = fs_mount_root(p);

	if (m == '/' || m == '/overlay')
		return '/tmp/.trash';

	if (substr(m, 0, 1) != '/')
		return '/tmp/.trash';

	return m + '/.trash';
}

function trash_roots() {
	let roots = [ '/tmp/.trash' ];
	let seen = { '/tmp/.trash': true };
	let out = capture('df -P | awk \'NR>1 && $6 != "/" {print $6}\'');

	for (let m in split(out, '\n')) {
		m = trim(m);

		if (m != '' && substr(m, 0, 1) == '/') {
			let r = m + '/.trash';

			if (!seen[r]) {
				seen[r] = true;
				push(roots, r);
			}
		}
	}

	return roots;
}

// Split ".../<root>/.trash/<rel>" into root (without trailing slash) and rel.
function trash_split(p) {
	let i = index(p, '/.trash/');

	if (i < 0)
		return [ null, null ];

	return [ substr(p, 0, i + 7), substr(p, i + 8) ];
}

function api_trash_list() {
	if (!need_token())
		return;

	let entries = [];
	let count = 0;

	for (let root in trash_roots()) {
		if (count >= 500 || !fs.access(root))
			continue;

		let names = fs.lsdir(root);

		if (names == null)
			continue;

		for (let f in names) {
			if (f == '.meta')
				continue;

			if (count >= 500)
				break;

			let full = root + '/' + f;
			let meta = read_file(root + '/.meta/' + f, 4096);

			if (meta == null)
				continue;

			let m = match(meta, /^([^\n\r]+)/);
			let st = fs.stat(full);
			let d = is_dir(st);

			count++;

			push(entries, {
				name: f,
				original: m ? m[1] : '',
				type: d ? 'dir' : 'file',
				size_fmt: d ? '' : fmt_size(st?.size),
				path: full,
				icon: d ? 'folder' : icon_for(f)
			});
		}
	}

	json_out({ entries: entries });
}

function api_trash_restore() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p || !fs.access(p)) { fail('ERR_NOTFOUND'); return; }

	let parts = trash_split(p);
	let root = parts[0], rel = parts[1];

	if (!root || !rel || rel == '') { fail('ERR_PATH'); return; }

	let meta = read_file(root + '/.meta/' + basename(p), 4096);
	let target = meta ? match(meta, /^([^\n\r]+)/) : null;

	if (!target) { fail('ERR_PATH'); return; }

	target = clean_path(target[1]);

	if (!target || target == '/') { fail('ERR_PATH'); return; }
	if (fs.access(target)) { fail('ERR_EXISTS'); return; }
	if (!mkdir_p(parent_of(target))) { fail('ERR_WRITE'); return; }

	if (!sh_ok('mv ' + shellquote(p) + ' ' + shellquote(target))) {
		fail('ERR_WRITE');
		return;
	}

	try { fs.unlink(root + '/.meta/' + basename(p)); } catch (e) {}

	ok({ path: target });
}

function api_trash_delete() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));

	if (!p) { fail('ERR_PATH'); return; }

	let parts = trash_split(p);
	let root = parts[0], rel = parts[1];

	if (!root || !rel || rel == '') { fail('ERR_PATH'); return; }

	try { fs.unlink(root + '/.meta/' + basename(p)); } catch (e) {}

	if (!sh_ok('rm -rf ' + shellquote(p))) { fail('ERR_WRITE'); return; }

	ok();
}

function api_trash_empty() {
	if (!need_token())
		return;

	for (let root in trash_roots()) {
		if (fs.access(root)) {
			sh_ok('rm -rf ' + shellquote(root) + ' && mkdir -p ' + shellquote(root) + '/.meta');
			chmod_path(root, '700');
		}
	}

	ok();
}

// ---------------------------------------------------------------------------
// background tasks (compress / extract / delete-to-trash)
// ---------------------------------------------------------------------------

function ztask_dir(id) {
	return ZT_ROOT + '/' + id;
}

function new_task_id() {
	return sprintf('%x%s', time(), hexrand(2));
}

const ZT_HEAD = [
	'#!/bin/sh',
	'D=@D@',
	'exec >>"$D/log" 2>&1',
	'echo $$ > "$D/pid"',
	'RC=0'
];

const ZT_COMPRESS = [
	'OUT=@OUT@',
	'FIRST=',
	'while IFS= read -r P; do',
	'\t[ -n "$FIRST" ] && continue',
	'\tFIRST="$P"',
	'done < "$D/paths"',
	'DIR=$(dirname "$FIRST")',
	'echo "$DIR" > "$D.dir"',
	'TOT=0',
	'while IFS= read -r P; do',
	'\tC=$(find "$P" 2>/dev/null | wc -l)',
	'\tTOT=$((TOT + C))',
	'done < "$D/paths"',
	'echo "$TOT" > "$D/total"',
	'set --',
	'while IFS= read -r P; do',
	'\tset -- "$@" "./${P##*/}"',
	'done < "$D/paths"',
	'cd "$DIR" || RC=1',
	'[ $RC -eq 0 ] && tar czf "$OUT" -v "$@"',
	'RC=$?',
	'if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi',
	'exit $RC'
];

const ZT_EXTRACT = [
	'P=@PATH@',
	'DIR=$(dirname "$P")',
	'echo "$DIR" > "$D.dir"',
	'LOWER=$(echo "$P" | tr \'A-Z\' \'a-z\')',
	'case "$LOWER" in',
	'\t*.tar.gz|*.tgz) TOT=$(tar tzf "$P" 2>/dev/null | wc -l) ;;',
	'\t*.tar.bz2)      TOT=$(tar tjf "$P" 2>/dev/null | wc -l) ;;',
	'\t*.tar.xz|*.txz) TOT=$(tar tJf "$P" 2>/dev/null | wc -l) ;;',
	'\t*.tar)          TOT=$(tar tf "$P" 2>/dev/null | wc -l) ;;',
	'\t*.zip)          TOT=$(unzip -l "$P" 2>/dev/null | tail -1 | awk \'{print $2}\') ;;',
	'\t*.gz)           TOT=1 ;;',
	'\t*.rar)          TOT=$(unrar lb "$P" 2>/dev/null | wc -l) ;;',
	'\t*)              TOT=0 ;;',
	'esac',
	'[ "$TOT" -gt 0 ] 2>/dev/null && echo "$TOT" > "$D/total"',
	'cd "$DIR" || RC=1',
	'if [ $RC -eq 0 ]; then',
	'case "$LOWER" in',
	'\t*.tar.gz|*.tgz) tar xzvf "$P" ;;',
	'\t*.tar.bz2)      tar xjvf "$P" ;;',
	'\t*.tar.xz|*.txz) tar xJvf "$P" ;;',
	'\t*.tar)          tar xvf "$P" ;;',
	'\t*.zip)          unzip -o "$P" ;;',
	'\t*.gz)           gzip -dk "$P" && echo "$P" ;;',
	'\t*.rar)          unrar x -o+ "$P" "$DIR/" ;;',
	'\t*)              RC=2 ;;',
	'esac',
	'RC=$?',
	'fi',
	'if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi',
	'exit $RC'
];

const ZT_DELETE = [
	'while IFS= read -r P; do',
	'\tif [ ! -e "$P" ]; then',
	'\t\techo "missing: $P"',
	'\t\tRC=1',
	'\t\tcontinue',
	'\tfi',
	'\tMNT=$(df -P "$P" 2>/dev/null | awk \'NR==2{print $NF}\')',
	'\tif [ -z "$MNT" ] || [ "$MNT" = "/" ] || [ "$MNT" = "/overlay" ]; then',
	'\t\tTRASH=/tmp/.trash',
	'\telse',
	'\t\tTRASH="$MNT/.trash"',
	'\tfi',
	'\tN=${P##*/}',
	'\tDST="$TRASH/$N"',
	'\ti=1',
	'\twhile [ -e "$DST" ]; do DST="$TRASH/${N}_$i"; i=$((i+1)); done',
	'\tmkdir -p "$TRASH/.meta" || { echo "fail: $P"; RC=1; continue; }',
	'\tif mv "$P" "$DST" && printf \'%s\\n\' "$P" > "$TRASH/.meta/${DST##*/}"; then',
	'\t\techo "ok: $P"',
	'\telse',
	'\t\techo "fail: $P"',
	'\t\tRC=1',
	'\tfi',
	'done < "$D/paths"',
	'if [ $RC -eq 0 ]; then echo done > "$D/state"; else echo error > "$D/state"; fi',
	'exit $RC'
];

function start_ztask(op, paths, out) {
	let id = new_task_id();
	let d = ztask_dir(id);

	if (!mkdir_p(d))
		return null;

	if (!write_file(d + '/paths', join('\n', paths) + '\n'))
		return null;

	let body;

	if (op == 'compress') {
		body = replace(join('\n', ZT_COMPRESS), /@OUT@/g, shellquote(out));
	}
	else if (op == 'extract') {
		body = replace(join('\n', ZT_EXTRACT), /@PATH@/g, shellquote(paths[0]));
	}
	else {
		body = join('\n', ZT_DELETE);
	}

	let head = replace(join('\n', ZT_HEAD), /@D@/g, shellquote(d));
	let script = head + '\n' + body + '\n';

	if (!write_file(d + '/script.sh', script))
		return null;

	if (!write_file(d + '/state', 'running'))
		return null;

	write_file(d + '/log', '');

	system('setsid sh ' + shellquote(d + '/script.sh') + ' </dev/null >/dev/null 2>&1 &');

	return id;
}

function api_ztask_start() {
	if (!need_token())
		return;

	let op = formvalue('op');
	let raw = formvalue('paths');

	if (op != 'compress' && op != 'extract' && op != 'delete') {
		fail('ERR_OP');
		return;
	}

	let paths = [];

	for (let line in split(raw, '\n')) {
		if (line == '')
			continue;

		if (length(paths) >= 200)
			break;

		let p = clean_path(line);

		if (p)
			push(paths, p);
	}

	if (length(paths) == 0) { fail('ERR_PATH'); return; }

	for (let p in paths) {
		if (p == '/' || index(p, '/.trash') >= 0) { fail('ERR_PATH'); return; }
		if (!fs.access(p)) { fail('ERR_NOTFOUND'); return; }
	}

	if (op == 'extract') {
		if (length(paths) != 1) { fail('ERR_OP'); return; }

		let lower = lc(paths[0]);

		if (!match(lower, /\.(tar\.gz|tgz|tar\.bz2|tar\.xz|txz|tar|zip|gz|rar)$/)) {
			fail('ERR_UNSUPPORTED');
			return;
		}
	}

	let out = null;

	if (op == 'compress') {
		let dir = parent_of(paths[0]);

		for (let p in paths)
			if (parent_of(p) != dir) {
				fail('ERR_SAME_DIR');
				return;
			}

		let rawout = formvalue('out');

		if (rawout != '') {
			let cp = clean_path(rawout);

			if (!cp || fs.access(cp)) { fail('ERR_EXISTS'); return; }

			out = cp;
		}
		else {
			let base = basename(paths[0]);

			out = dir + '/' + base + '.tar.gz';

			let i = 1;

			while (fs.access(out)) {
				out = dir + '/' + base + '_' + i + '.tar.gz';
				i++;
			}
		}

		if (!is_dir_path(parent_of(out))) { fail('ERR_NOT_DIR'); return; }
	}

	let id = start_ztask(op, paths, out);

	if (!id) { fail('ERR_OP'); return; }

	ok({ task: id, out: out });
}

function api_ztask_status() {
	if (!need_token())
		return;

	let id = formvalue('task');

	if (!match(id, /^[A-Fa-f0-9]+$/) || length(id) > 40) { fail('ERR_PATH'); return; }

	let d = ztask_dir(id);

	if (!fs.access(d)) {
		json_out({ state: 'unknown', done: 0, total: -1 });
		return;
	}

	let state = trim(read_file(d + '/state', 64) ?? 'unknown');
	let done = tonum(trim(capture('wc -l < ' + shellquote(d + '/log'))), 0);
	let total = -1;
	let ts = read_file(d + '/total', 64);

	if (ts != null) {
		let m = match(ts, /([0-9]+)/);

		if (m)
			total = tonum(m[1], -1);
	}

	let out = { state: state, done: done, total: total };

	if (state == 'error') {
		let tail = replace(capture('tail -n 4 ' + shellquote(d + '/log')), /\n+$/g, '');

		if (tail != '')
			out.msg = tail;
	}

	json_out(out);
}

function api_ztask_cancel() {
	if (!need_token())
		return;

	let id = formvalue('task');

	if (!match(id, /^[A-Fa-f0-9]+$/) || length(id) > 40) { fail('ERR_PATH'); return; }

	let d = ztask_dir(id);
	let raw = read_file(d + '/pid', 32);
	let pid = null;

	if (raw != null) {
		let m = match(raw, /([0-9]+)/);

		if (m)
			pid = tonum(m[1], null);
	}

	if (pid != null && pid > 0)
		system('kill -TERM -' + pid + ' 2>/dev/null; sleep 1; kill -KILL -' + pid + ' 2>/dev/null');

	write_file(d + '/state', 'cancelled');

	ok();
}

// ---------------------------------------------------------------------------
// uploads
// ---------------------------------------------------------------------------

function session_dir(id) {
	return SESS_ROOT + '/' + id;
}

function read_meta(sess) {
	let raw = read_file(sess + '/meta', 4096);

	if (raw == null)
		return null;

	let meta = {};

	for (let line in split(raw, '\n')) {
		let m = match(line, /^([A-Za-z0-9_]+)=(.*)$/);

		if (m)
			meta[m[1]] = m[2];
	}

	if (meta.id == null)
		return null;

	return meta;
}

function new_session(kind, dir, name, size) {
	mkdir_p(SESS_ROOT);

	let id = 's' + hexrand(8);
	let sess = session_dir(id);

	if (!mkdir_p(sess))
		return [ null, null ];

	system('chmod 700 ' + shellquote(sess));

	let token = hexrand(16);
	let meta = 'id=' + id + '\n'
		+ 'kind=' + kind + '\n'
		+ 'dir=' + (dir ?? '') + '\n'
		+ 'name=' + name + '\n'
		+ 'size=' + size + '\n';

	write_file(sess + '/meta', meta);
	write_file(sess + '/token', token + '\n');
	write_file(sess + '/size', size + '\n');
	write_file(sess + '/data', '');

	system('chmod 600 ' + shellquote(sess + '/token'));

	return [ id, token ];
}

function api_upload_start() {
	if (!need_token())
		return;

	let p = clean_path(formvalue('path'));
	let name = clean_name(formvalue('name'));
	let size = tonum(formvalue('size'), 0);

	if (!p || !name) { fail('ERR_NAME'); return; }
	if (!is_dir_path(p)) { fail('ERR_NOT_DIR'); return; }
	if (size < 0 || size > MAX_UPLOAD) { fail('ERR_TOO_LARGE'); return; }

	prune_old();

	let sess = new_session('file', p, name, size);

	if (!sess[0]) { fail('ERR_WRITE'); return; }

	json_out({
		ok: true, id: sess[0], token: sess[1],
		cgi_chunk: 8388608, lua_chunk: 57344
	});
}

// Fallback for servers where the upload CGI is not reachable: small chunks
// are appended through LuCI itself (request bodies are capped at 100 KiB).
function api_upload_chunk() {
	if (!need_token())
		return;

	let id = formvalue('id');
	let offset = tonum(formvalue('offset'), 0);

	if (!match(id, /^[A-Za-z0-9_-]+$/) || length(id) > 64) { fail('ERR_PATH'); return; }

	let sess = session_dir(id);
	let meta = read_meta(sess);

	if (meta == null) { fail('ERR_NOTFOUND'); return; }

	let data = http.content() ?? '';

	if (length(data) == 0) { fail('ERR_EMPTY'); return; }
	if (length(data) > 65536) { fail('ERR_TOO_LARGE'); return; }

	let datafile = sess + '/data';
	let st = fs.stat(datafile);
	let cur = st ? tonum(st.size, 0) : 0;

	if (cur != offset) {
		json_out({ error: 'ERR_OFFSET', code: 'ERR_OFFSET', size: cur });
		return;
	}

	// ucode opens "r+" with O_TRUNC, so append; the offset check above already
	// guaranteed that appending continues exactly at the received offset.
	let f = fs.open(datafile, 'a') ?? fs.open(datafile, 'w');

	if (!f) { fail('ERR_WRITE'); return; }

	let okw = false;

	try {
		okw = (f.write(data) != null);
	}
	catch (e) {}

	f.close();

	if (!okw) { fail('ERR_WRITE'); return; }

	let st2 = fs.stat(datafile);

	json_out({ ok: true, size: st2 ? tonum(st2.size, 0) : (offset + length(data)) });
}

function api_upload_status() {
	if (!need_token())
		return;

	let id = formvalue('id');

	if (!match(id, /^[A-Za-z0-9_-]+$/) || length(id) > 64) { fail('ERR_PATH'); return; }

	let meta = read_meta(session_dir(id));

	if (meta == null) { fail('ERR_NOTFOUND'); return; }

	let st = fs.stat(session_dir(id) + '/data');

	json_out({
		size: st ? tonum(st.size, 0) : 0,
		declared: tonum(meta.size, 0),
		name: meta.name
	});
}

function copy_stream(inp, outp) {
	let okw = true;

	try {
		while (true) {
			let chunk = inp.read(131072);

			if (chunk == null || chunk == '')
				break;

			if (outp.write(chunk) == null) {
				okw = false;
				break;
			}
		}
	}
	catch (e) {
		okw = false;
	}

	return okw;
}

function api_upload_finish() {
	if (!need_token())
		return;

	let id = formvalue('id');

	if (!match(id, /^[A-Za-z0-9_-]+$/) || length(id) > 64) { fail('ERR_PATH'); return; }

	let sess = session_dir(id);
	let meta = read_meta(sess);

	if (meta == null || meta.kind != 'file') { fail('ERR_NOTFOUND'); return; }

	let declared = tonum(meta.size, 0);
	let datafile = sess + '/data';
	let st = fs.stat(datafile);
	let actual = st ? tonum(st.size, 0) : 0;

	if (declared > 0 && actual != declared) {
		json_out({ error: 'ERR_SIZE', code: 'ERR_SIZE', size: actual, declared: declared });
		return;
	}

	let dir = clean_path(meta.dir);

	if (!dir || !is_dir_path(dir)) { fail('ERR_NOT_DIR'); return; }

	let name = clean_name(meta.name);

	if (!name) { fail('ERR_NAME'); return; }

	let final_name = dedupe_name(dir, name);
	let target = dir + '/' + final_name;
	let f = fs.open(datafile, 'r');

	if (!f) { fail('ERR_READ'); return; }

	let out = fs.open(target, 'w');

	if (!out) {
		f.close();
		fail('ERR_WRITE');
		return;
	}

	let copied = copy_stream(f, out);

	f.close();
	out.close();

	if (!copied) {
		try { fs.unlink(target); } catch (e) {}
		fail('ERR_WRITE');
		return;
	}

	system('chmod 644 ' + shellquote(target));
	sh_ok('rm -rf ' + shellquote(sess));

	ok({ path: target, name: final_name, size: actual });
}

function api_upload_cancel() {
	if (!need_token())
		return;

	let id = formvalue('id');

	if (!match(id, /^[A-Za-z0-9_-]+$/) || length(id) > 64) { ok(); return; }

	sh_ok('rm -rf ' + shellquote(session_dir(id)));

	ok();
}

// ---------------------------------------------------------------------------
// installer
// ---------------------------------------------------------------------------

function os_release() {
	let raw = read_file('/etc/openwrt_release', 8192) ?? '';
	let m = match(raw, /DISTRIB_RELEASE=['"]?([A-Za-z0-9._-]+)/);
	let rel = m ? m[1] : null;

	m = match(raw, /DISTRIB_DESCRIPTION=['"]?([^'"\n]+)/);
	let desc = m ? m[1] : null;

	return [ rel, desc ];
}

// Returns capabilities plus the policy era. OpenWrt 25.12+ uses apk only,
// 24.10 and older use opkg only; the era also decides which package tile the
// UI may show and which uploads the backend accepts.
function install_caps() {
	let rel_info = os_release();
	let rel = rel_info[0];
	let desc = rel_info[1];
	let maj = null, min = null;

	if (rel != null) {
		let m = match(rel, /^([0-9]+)\.([0-9]+)/);

		if (m) {
			maj = tonum(m[1], null);
			min = tonum(m[2], null);
		}
	}

	let has_opkg = command_exists('opkg');
	let has_apk = command_exists('apk');
	let era = 'unknown';

	if (maj != null) {
		if (maj > 25 || (maj == 25 && min >= 12))
			era = 'apk';
		else
			era = 'ipk';
	}
	else if (has_apk && !has_opkg) {
		// Development snapshots do not carry a numeric release.
		era = 'apk';
	}
	else if (has_opkg && !has_apk) {
		era = 'ipk';
	}

	let ipk, apk;

	if (era == 'apk') {
		ipk = false;
		apk = has_apk;
	}
	else if (era == 'ipk') {
		ipk = has_opkg;
		apk = false;
	}
	else {
		ipk = has_opkg;
		apk = has_apk;
	}

	return {
		release: rel, description: desc, era: era,
		opkg: has_opkg, apk_bin: has_apk,
		ipk: ipk, apk: apk
	};
}

function install_kind_of(name) {
	let m = match(name, /\.([A-Za-z0-9]+)$/);
	let ext = m ? lc(m[1]) : '';

	if (ext == 'ipk') return 'ipk';
	if (ext == 'apk') return 'apk';
	if (ext == 'sh' || ext == 'run') return 'script';

	return null;
}

function check_install_kind(name) {
	let kind = install_kind_of(name);

	if (!kind)
		return [ null, 'ERR_UNSUPPORTED' ];

	let caps = install_caps();

	if (kind == 'ipk' && !caps.ipk)
		return [ null, (caps.era == 'apk') ? 'ERR_IPK_DISABLED' : 'ERR_NO_OPKG' ];

	if (kind == 'apk' && !caps.apk)
		return [ null, (caps.era == 'ipk') ? 'ERR_APK_DISABLED' : 'ERR_NO_APK' ];

	return [ kind, null, caps ];
}

function read_install_state() {
	let t = {};
	let raw = read_file(INST_STATE, 8192);

	if (raw == null)
		return t;

	for (let line in split(raw, '\n')) {
		let m = match(line, /^([A-Za-z0-9_]+)=(.*)$/);

		if (m)
			t[m[1]] = m[2];
	}

	return t;
}

function write_install_state(t) {
	mkdir_p(INST_ROOT);

	let parts = [];

	for (let k in [ 'DIR', 'NAME', 'KIND', 'START' ])
		if (t[k] != null)
			push(parts, k + '=' + t[k]);

	return write_file(INST_STATE, join('\n', parts) + '\n');
}

function install_alive() {
	let st = read_install_state();

	if (st.DIR == null)
		return false;

	if (fs.access(st.DIR + '/rc'))
		return false;

	if (fs.access(st.DIR + '/cancelled'))
		return false;

	let pid = null;
	let raw = read_file(st.DIR + '/pid', 64);

	if (raw != null) {
		let m = match(raw, /([0-9]+)/);

		if (m)
			pid = tonum(m[1], null);
	}

	if (pid == null) {
		// Script has not written its pid yet; give it a minute before
		// declaring it dead (covers a failed setsid launch).
		let stt = fs.stat(st.DIR + '/run.sh');

		if (stt == null)
			return false;

		return (time() - tonum(stt.mtime, 0)) < 60;
	}

	return fs.access('/proc/' + pid) != null;
}

function sanitize_args(args) {
	if (args == null || args == '')
		return '';

	if (length(args) > 500)
		return null;

	if (!match(args, /^[A-Za-z0-9%._\/:=@+ \t-]+$/))
		return null;

	let parts = [];

	for (let w in match(args, /[^ \t\n\r]+/g) ?? [])
		push(parts, shellquote((type(w) == 'array') ? w[0] : w));

	return join(' ', parts);
}

function install_command(kind, file, args) {
	if (kind == 'ipk')
		return 'opkg install ' + shellquote(file);

	if (kind == 'apk')
		return 'apk add --allow-untrusted ' + shellquote(file);

	return shellquote(file) + ((args != null && args != '') ? (' ' + args) : '');
}

function start_runner(dir, kind, cmd, name) {
	mkdir_p(dir);

	try { fs.unlink(dir + '/cancelled'); } catch (e) {}
	try { fs.unlink(dir + '/rc'); } catch (e) {}

	write_file(dir + '/output.log', '');

	let lt = localtime(time());
	let stamp = sprintf('%04d-%02d-%02d %02d:%02d:%02d',
		lt.year, lt.mon, lt.mday, lt.hour, lt.min, lt.sec);

	let script = [
		'#!/bin/sh',
		'D=' + shellquote(dir),
		'exec >>"$D/output.log" 2>&1',
		'echo ' + shellquote('[fileassistant] started ' + stamp),
		'echo ' + shellquote('[fileassistant] ' + kind + ': ' + name),
		'echo $$ > "$D/pid"',
		'(' + cmd + ')',
		'RC=$?',
		'echo "[fileassistant] exited with status $RC at $(date \'+%Y-%m-%d %H:%M:%S\')"',
		'echo $RC > "$D/rc"',
		'exit $RC'
	];

	if (!write_file(dir + '/run.sh', join('\n', script) + '\n'))
		return false;

	write_install_state({
		DIR: dir,
		NAME: name,
		KIND: kind,
		START: stamp
	});

	system('setsid sh ' + shellquote(dir + '/run.sh') + ' </dev/null >/dev/null 2>&1 &');

	return true;
}

function installed_version() {
	let raw = read_file('/lib/apk/db/installed', 8388608);
	let name = '';

	if (raw != null) {
		for (let line in split(raw, '\n')) {
			if (substr(line, 0, 2) == 'P:') {
				name = substr(line, 2);
			}
			else if (substr(line, 0, 2) == 'V:' && name == 'luci-app-fileassistant') {
				let v = trim(substr(line, 2));

				if (v != '')
					return v;
			}
		}
	}

	raw = read_file('/usr/lib/opkg/info/luci-app-fileassistant.control', 4096);

	if (raw != null) {
		let m = match(raw, /Version:\s*([^\n\r]+)/);

		if (m && trim(m[1]) != '')
			return trim(m[1]);
	}

	return APP_VERSION;
}

function api_capabilities() {
	if (!need_token())
		return;

	let caps = install_caps();

	caps.version = installed_version();

	json_out(caps);
}

function api_install_start() {
	if (!need_token())
		return;

	let name = clean_name(formvalue('name'));
	let size = tonum(formvalue('size'), 0);

	if (!name) { fail('ERR_NAME'); return; }

	let checked = check_install_kind(name);

	if (!checked[0]) { fail(checked[1] ?? 'ERR_UNSUPPORTED'); return; }

	let kind = checked[0];

	if (size > MAX_INSTALL) { fail('ERR_TOO_LARGE'); return; }

	prune_old();

	let sess = new_session('install', '', name, size);

	if (!sess[0]) { fail('ERR_WRITE'); return; }

	json_out({
		ok: true, id: sess[0], token: sess[1], kind: kind,
		cgi_chunk: 8388608, lua_chunk: 57344
	});
}

function api_install_run() {
	if (!need_token())
		return;

	if (install_alive()) { fail('ERR_BUSY'); return; }

	let id = formvalue('id');

	if (!match(id, /^[A-Za-z0-9_-]+$/) || length(id) > 64) { fail('ERR_PATH'); return; }

	let sess = session_dir(id);
	let meta = read_meta(sess);

	if (meta == null || meta.kind != 'install') { fail('ERR_NOTFOUND'); return; }

	let name = clean_name(meta.name);

	if (!name) { fail('ERR_NAME'); return; }

	let checked = check_install_kind(name);

	if (!checked[0]) { fail(checked[1] ?? 'ERR_UNSUPPORTED'); return; }

	let kind = checked[0];
	let declared = tonum(meta.size, 0);
	let st = fs.stat(sess + '/data');
	let actual = st ? tonum(st.size, 0) : 0;

	if (declared > 0 && actual != declared) {
		json_out({ error: 'ERR_SIZE', code: 'ERR_SIZE', size: actual, declared: declared });
		return;
	}

	if (actual == 0) { fail('ERR_EMPTY'); return; }

	let args = sanitize_args(formvalue('args'));

	if (kind == 'script' && args == null) { fail('ERR_ARGS'); return; }

	let dir = INST_ROOT + '/' + id;

	mkdir_p(dir);

	let file = dir + '/' + name;
	let fin = fs.open(sess + '/data', 'r');

	if (!fin) { fail('ERR_READ'); return; }

	let fout = fs.open(file, 'w');

	if (!fout) {
		fin.close();
		fail('ERR_WRITE');
		return;
	}

	copy_stream(fin, fout);

	fin.close();
	fout.close();

	system('chmod 700 ' + shellquote(file));
	sh_ok('rm -rf ' + shellquote(sess));

	let cmd = install_command(kind, file, args);

	if (!start_runner(dir, kind, cmd, name)) { fail('ERR_WRITE'); return; }

	ok({ id: id, name: name });
}

function api_install_fetch() {
	if (!need_token())
		return;

	if (install_alive()) { fail('ERR_BUSY'); return; }

	let url = formvalue('url');

	if (length(url) == 0 || length(url) > 1000 || has_control(url)) { fail('ERR_URL'); return; }
	if (!match(url, /^https?:\/\/[^ \t\n\r]+$/)) { fail('ERR_URL'); return; }

	let urlpath = url;
	let q = index(urlpath, '?');

	if (q >= 0)
		urlpath = substr(urlpath, 0, q);

	q = index(urlpath, '#');

	if (q >= 0)
		urlpath = substr(urlpath, 0, q);

	let m = match(urlpath, /([^\/]+)$/);

	if (!m) { fail('ERR_URL'); return; }

	let base = replace(m[1], /%[A-Fa-f0-9][A-Fa-f0-9]/g, '_');

	let name = clean_name(base);

	if (!name) { fail('ERR_NAME'); return; }

	let checked = check_install_kind(name);

	if (!checked[0]) { fail(checked[1] ?? 'ERR_UNSUPPORTED'); return; }

	let kind = checked[0];
	let args = sanitize_args(formvalue('args'));

	if (kind == 'script' && args == null) { fail('ERR_ARGS'); return; }

	let id = 'f' + hexrand(8);
	let dir = INST_ROOT + '/' + id;

	mkdir_p(dir);

	let target = dir + '/' + name;
	let dl;

	if (command_exists('curl')) {
		dl = 'curl -fL --connect-timeout 20 -o ' + shellquote(target) + ' ' + shellquote(url);
	}
	else if (command_exists('wget')) {
		dl = 'wget -O ' + shellquote(target) + ' ' + shellquote(url);
	}
	else {
		fail('ERR_NO_DOWNLOADER');
		return;
	}

	let cmd = dl + '\n'
		+ 'chmod 700 ' + shellquote(target) + '\n'
		+ install_command(kind, target, args);

	let script_kind = (kind == 'script') ? 'script' : kind;

	if (!start_runner(dir, 'fetch/' + script_kind, cmd, name)) { fail('ERR_WRITE'); return; }

	ok({ id: id, name: name });
}

function api_install_status() {
	if (!need_token())
		return;

	let st = read_install_state();

	if (st.DIR == null) {
		json_out({ state: 'idle' });
		return;
	}

	let rc = null;
	let rcraw = read_file(st.DIR + '/rc', 64);

	if (rcraw != null) {
		let m = match(rcraw, /-?[0-9]+/);

		if (m)
			rc = tonum(m[0], null);
	}

	let state;

	if (fs.access(st.DIR + '/cancelled'))
		state = 'cancelled';
	else if (rc != null)
		state = (rc == 0) ? 'done' : 'error';
	else if (install_alive())
		state = 'running';
	else
		state = 'stopped';

	let logsz = 0;
	let lst = fs.stat(st.DIR + '/output.log');

	if (lst)
		logsz = tonum(lst.size, 0);

	json_out({
		state: state, rc: rc, name: st.NAME, kind: st.KIND,
		dir: st.DIR, started: st.START, log_size: logsz
	});
}

function api_install_log() {
	if (!need_token())
		return;

	let st = read_install_state();

	if (st.DIR == null) {
		json_out({ data: '', offset: 0, state: 'idle' });
		return;
	}

	let offset = tonum(formvalue('offset'), 0);
	let log = st.DIR + '/output.log';
	let lst = fs.stat(log);
	let size = lst ? tonum(lst.size, 0) : 0;

	if (offset < 0 || offset > size)
		offset = 0;

	let data = '';

	if (size > offset) {
		let f = fs.open(log, 'r');

		if (f) {
			try {
				f.seek(offset, 'set');
				data = f.read(min(65536, size - offset)) ?? '';
			}
			catch (e) {}

			f.close();
		}
	}

	let rc = null;
	let rcraw = read_file(st.DIR + '/rc', 64);

	if (rcraw != null) {
		let m = match(rcraw, /-?[0-9]+/);

		if (m)
			rc = tonum(m[0], null);
	}

	json_out({
		data: data, offset: size, rc: rc,
		running: install_alive(),
		cancelled: (fs.access(st.DIR + '/cancelled') != null)
	});
}

function api_install_cancel() {
	if (!need_token())
		return;

	let st = read_install_state();

	if (st.DIR == null) { ok(); return; }

	let raw = read_file(st.DIR + '/pid', 64);
	let pid = null;

	if (raw != null) {
		let m = match(raw, /([0-9]+)/);

		if (m)
			pid = tonum(m[1], null);
	}

	if (pid != null && pid > 0)
		system('kill -TERM -' + pid + ' 2>/dev/null; sleep 1; kill -KILL -' + pid + ' 2>/dev/null');

	write_file(st.DIR + '/cancelled', '1');

	ok();
}

function api_install_clean() {
	if (!need_token())
		return;

	if (install_alive()) { fail('ERR_BUSY'); return; }

	let st = read_install_state();

	if (st.DIR != null)
		sh_ok('rm -rf ' + shellquote(st.DIR));

	try { fs.unlink(INST_STATE); } catch (e) {}

	ok();
}

// ---------------------------------------------------------------------------
// about / disk information
// ---------------------------------------------------------------------------

function sysfs_trim(path) {
	return trim(read_file(path, 256) ?? '');
}

function detect_emmc() {
	let dev = null;

	for (let i = 0; i <= 9; i++)
		if (fs.access('/dev/mmcblk' + i + 'boot0')) {
			dev = '/dev/mmcblk' + i;
			break;
		}

	if (dev == null)
		return null;

	let out = capture('mmc extcsd read ' + shellquote(dev));

	if (!match(out, /PRE_EOL_INFO/))
		return null;

	let hexfield = (pat) => {
		let m = match(out, pat);
		return m ? tonum(int(m[1], 16), 0) : 0;
	};

	let a = hexfield(/TYP_A[^:]*:\s*0x([A-Fa-f0-9]+)/);
	let b = hexfield(/TYP_B[^:]*:\s*0x([A-Fa-f0-9]+)/);
	let eol = hexfield(/PRE_EOL_INFO[^:]*:\s*0x([A-Fa-f0-9]+)/);
	let sec = hexfield(/SEC_COUNT[^:]*:\s*0x([A-Fa-f0-9]+)/);

	if (a == 0 && b == 0 && eol == 0)
		return null;

	let m = match(dev, /mmcblk([0-9]+)/);
	let blk = m ? 'mmcblk' + m[1] : 'mmcblk1';
	let model = sysfs_trim('/sys/block/' + blk + '/device/name');
	let date = sysfs_trim('/sys/block/' + blk + '/device/date');
	let size = sec * 512;

	return {
		name: m ? m[1] : '0',
		model: model,
		date: date,
		life_a: max(0, 100 - a * 10),
		life_b: max(0, 100 - b * 10),
		eol: eol,
		size: size,
		size_fmt: fmt_size(size)
	};
}

function diskstats_of(dev) {
	let out = capture('grep \' ' + dev + ' \' /proc/diskstats');

	if (out == '')
		return [ 0, 0 ];

	let fields = [];
	let m = match(out, /^\s*(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)/);

	if (!m)
		return [ 0, 0 ];

	return [ tonum(m[3], 0), tonum(m[7], 0) ];
}

function disk_power_state(dev) {
	let out = capture('hdparm -C ' + shellquote('/dev/' + dev) + ' 2>&1');

	if (match(out, /standby/))
		return 'standby';

	if (match(out, /active\/idle/))
		return 'idle';

	if (match(out, /SG_IO/) || match(out, /Unknown/))
		return 'unsupported';

	return 'unknown';
}

function api_disk_status() {
	if (!need_token())
		return;

	let disks = [];
	let out = capture('ls /sys/block/');

	for (let d in split(out, '\n')) {
		d = trim(d);

		if (!match(d, /^sd[a-z]+$/))
			continue;

		let rot = sysfs_trim('/sys/block/' + d + '/queue/rotational');
		let size = tonum(sysfs_trim('/sys/block/' + d + '/size'), 0);
		let rem = sysfs_trim('/sys/block/' + d + '/removable');
		let state = disk_power_state(d);
		let io = diskstats_of(d);
		let ioerr = tonum(sysfs_trim('/sys/block/' + d + '/device/ioerr_cnt'), 0);

		if (rem == '1') {
			push(disks, { name: d, state: state, reads: io[0], writes: io[1], type: 'usb', ioerr: ioerr });
		}
		else if (rot == '1' && size >= 209715200 && state != 'unsupported') {
			push(disks, { name: d, state: state, reads: io[0], writes: io[1], type: 'hdd', ioerr: ioerr });
		}
	}

	json_out({ disks: disks, emmc: detect_emmc() });
}

function api_disk_info() {
	if (!need_token())
		return;

	let disk = formvalue('disk');

	if (disk == 'emmc') {
		let em = detect_emmc();

		if (em == null) {
			json_out({ ok: false });
			return;
		}

		let m = match(capture('grep mmcblk ' + shellquote('/proc/mounts') + ' | head -1'),
			/^\S+\s+(\S+)\s+(\S+)/);

		em.mount = m ? m[1] : '';

		json_out({ ok: true, disk: 'emmc', emmc: em });
		return;
	}

	if (!match(disk, /^sd[a-z]+$/)) { fail('ERR_PATH'); return; }

	let dev = '/dev/' + disk;
	let state = disk_power_state(disk);
	let df = df_for(dev + '1');
	let total = df[0], used = df[1], avail = df[2];
	let io = diskstats_of(disk);
	let model = sysfs_trim('/sys/block/' + disk + '/device/model');
	let vendor = sysfs_trim('/sys/block/' + disk + '/device/vendor');
	let firmware = sysfs_trim('/sys/block/' + disk + '/device/rev');
	let capacity = tonum(sysfs_trim('/sys/block/' + disk + '/size'), 0) * 512;
	let serial = '', rotation = '', health = '', hours = 0, cycles = 0, temp = 0;
	let sm = capture('smartctl -a ' + shellquote(dev) + ' 2>&1');

	if (sm != '') {
		let m = match(sm, /Device Model:[ \t]*([^\n]*)/);
		if (m) model = trim(m[1]);

		m = match(sm, /Serial Number:[ \t]*([^\n]*)/);
		if (m) serial = trim(m[1]);

		m = match(sm, /Firmware Version:[ \t]*([^\n]*)/);
		if (m) firmware = trim(m[1]);

		m = match(sm, /Rotation Rate:[ \t]*([^\n]*)/);
		if (m) rotation = trim(m[1]);

		m = match(sm, /result:\s*(\S+)/);
		if (m) health = m[1];

		m = match(sm, /User Capacity:\s*([0-9,]+) bytes/);
		if (m) capacity = tonum(replace(m[1], /,/g, ''), capacity);

		// SMART attribute rows end with " - <raw value> ..."; the attribute
		// name identifies the row.
		let attr = (name) => {
			for (let line in split(sm, '\n')) {
				if (index(line, name) < 0)
					continue;

				let n = match(line, /[ \t]-[ \t]+([0-9]+)/);

				if (n)
					return tonum(n[1], 0);
			}

			return 0;
		};

		hours = attr('Power_On_Hours');
		cycles = attr('Power_Cycle_Count');
		temp = attr('Temperature_Celsius');
	}

	let ioerr = tonum(sysfs_trim('/sys/block/' + disk + '/device/ioerr_cnt'), 0);
	let rem = sysfs_trim('/sys/block/' + disk + '/removable');

	json_out({
		ok: true, disk: disk, state: state, type: (rem == '1') ? 'usb' : 'hdd',
		total: total, used: used, available: avail,
		total_fmt: fmt_size(total), used_fmt: fmt_size(used), available_fmt: fmt_size(avail),
		reads: io[0], writes: io[1],
		model: model, vendor: vendor, serial: serial, firmware: firmware,
		capacity: capacity, capacity_fmt: fmt_size(capacity),
		rotation: rotation, health: health, hours: hours, cycles: cycles, temp: temp,
		ioerr: ioerr, emmc: detect_emmc()
	});
}

function api_about() {
	if (!need_token())
		return;

	let caps = install_caps();

	json_out({
		name: 'luci-app-fileassistant',
		version: installed_version(),
		release: caps.release,
		ipk: caps.ipk,
		apk: caps.apk,
		era: caps.era,
		url: 'https://github.com/Arthur97172/luci-app-fileassistant'
	});
}

// ---------------------------------------------------------------------------
// dispatch
// ---------------------------------------------------------------------------

const HANDLERS = {
	list: api_list,
	stat: api_stat,
	download: api_download,
	raw: api_raw,
	zipdl: api_zipdl,
	readfile: api_readfile,
	writefile: api_writefile,
	mkdir: api_mkdir,
	mkfile: api_mkfile,
	chmod: api_chmod,
	copy: api_copy,
	move: api_move,
	rename: api_rename,
	symlink: api_symlink,
	info: api_info,
	search: api_search,
	dirsize: api_dirsize,
	trash_list: api_trash_list,
	trash_restore: api_trash_restore,
	trash_delete: api_trash_delete,
	trash_empty: api_trash_empty,
	settings: api_settings,
	about: api_about,
	capabilities: api_capabilities,
	disk_status: api_disk_status,
	disk_info: api_disk_info,
	ztask_start: api_ztask_start,
	ztask_status: api_ztask_status,
	ztask_cancel: api_ztask_cancel,
	upload_start: api_upload_start,
	upload_chunk: api_upload_chunk,
	upload_status: api_upload_status,
	upload_finish: api_upload_finish,
	upload_cancel: api_upload_cancel,
	install_start: api_install_start,
	install_run: api_install_run,
	install_fetch: api_install_fetch,
	install_status: api_install_status,
	install_log: api_install_log,
	install_cancel: api_install_cancel,
	install_clean: api_install_clean
};

function api(...args) {
	let ep = (type(args[0]) == 'string') ? args[0] : '';
	let fn = HANDLERS[ep];

	if (type(fn) != 'function') {
		fail('ERR_NOTFOUND');
		return;
	}

	try {
		fn();
	}
	catch (e) {
		warn(sprintf('fileassistant: %s failed: %s\n', ep, e));

		if (!http.eoh)
			fail('ERR_INTERNAL');
		else
			http.close();
	}
}

return { api: api };
