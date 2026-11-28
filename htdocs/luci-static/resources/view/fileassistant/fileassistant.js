'use strict';
'require view';

/*
 * LuCI File Assistant - files and package installer in one page.
 *
 * Everything runs from this single view: the backend is the ucode module
 * fileassistant.api (dispatched through admin/system/fileassistant/api/*)
 * and the chunk upload receiver is /cgi-bin/fileassistant-upload, also
 * written in ucode. No inline HTML is ever injected with unescaped user
 * data; all dynamic markup goes through esc().
 */

function FileAssistantApp() {
	this.root = null;
	this.timers = [];
	this.themeObserver = null;
}

var ICON_PATHS = {
	folder: '<path d="M3 7.5A2.5 2.5 0 0 1 5.5 5H9l2 2h7.5A2.5 2.5 0 0 1 21 9.5v7A2.5 2.5 0 0 1 18.5 19h-13A2.5 2.5 0 0 1 3 16.5z"/>',
	file: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/>',
	image: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><circle cx="9" cy="10" r="1.6"/><path d="M4 17l4.5-4.5 3 3L15 12l5 5"/>',
	video: '<rect x="3" y="6" width="13" height="12" rx="2.2"/><path d="M16 10.5l5-3v9l-5-3z"/>',
	audio: '<path d="M9 18V6l10-2v12"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="16.5" cy="16" r="2.5"/>',
	archive: '<rect x="3" y="4" width="18" height="16" rx="2.2"/><path d="M12 4v3M12 10v2M12 15v2"/>',
	text: '<path d="M6 4h9l4 4v12H6z"/><path d="M15 4v4h4"/><path d="M9 13h6M9 16.5h4.5"/>',
	pdf: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M8.5 17.5c2-1.2 5-1.6 7-1"/>',
	package: '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9z"/><path d="M4 7.5l8 4.5 8-4.5M12 12v9"/>',
	script: '<rect x="3" y="4" width="18" height="16" rx="2.2"/><path d="M7 9l3 3-3 3M13 15h4"/>',
	upload: '<path d="M12 16V4"/><path d="M7 9l5-5 5 5"/><path d="M4 16v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>',
	download: '<path d="M12 4v12"/><path d="M7 11l5 5 5-5"/><path d="M4 18v1a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-1"/>',
	folderPlus: '<path d="M3 7.5A2.5 2.5 0 0 1 5.5 5H9l2 2h7.5A2.5 2.5 0 0 1 21 9.5v7A2.5 2.5 0 0 1 18.5 19h-13A2.5 2.5 0 0 1 3 16.5z"/><path d="M12 11v5M9.5 13.5h5"/>',
	filePlus: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M12 11.5v5M9.5 14h5"/>',
	search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
	trash: '<path d="M4 7h16"/><path d="M9 7V4.5h6V7"/><path d="M6 7l1 13h10l1-13"/><path d="M10 11v6M14 11v6"/>',
	check: '<path d="M4.5 12.5l5 5 10-11"/>',
	x: '<path d="M6 6l12 12M18 6L6 18"/>',
	chevronRight: '<path d="M9 5l7 7-7 7"/>',
	chevronLeft: '<path d="M15 5l-7 7 7 7"/>',
	chevronDown: '<path d="M5 9l7 7 7-7"/>',
	dots: '<circle cx="5" cy="12" r="1.4"/><circle cx="12" cy="12" r="1.4"/><circle cx="19" cy="12" r="1.4"/>',
	edit: '<path d="M4 20h4l11-11-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>',
	copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>',
	move: '<path d="M3 7.5A2.5 2.5 0 0 1 5.5 5H9l2 2h7.5A2.5 2.5 0 0 1 21 9.5v7A2.5 2.5 0 0 1 18.5 19h-13A2.5 2.5 0 0 1 3 16.5z"/><path d="M10 13h5M13 10.5l2.5 2.5-2.5 2.5"/>',
	info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5.5"/><circle cx="12" cy="8" r="0.9"/>',
	disk: '<ellipse cx="12" cy="6" rx="7.5" ry="3"/><path d="M4.5 6v12c0 1.65 3.36 3 7.5 3s7.5-1.35 7.5-3V6"/><path d="M4.5 12c0 1.65 3.36 3 7.5 3s7.5-1.35 7.5-3"/>',
	settings: '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2.2"/><circle cx="9" cy="17" r="2.2"/>',
	refresh: '<path d="M20 11a8 8 0 1 0-2.34 5.66"/><path d="M20 5v6h-6"/>',
	back: '<path d="M19 12H5"/><path d="M11 6l-6 6 6 6"/>',
	sort: '<path d="M8 5v14"/><path d="M5 8l3-3 3 3"/><path d="M16 19V5"/><path d="M13 16l3 3 3-3"/>',
	grid: '<rect x="4" y="4" width="7" height="7" rx="1.6"/><rect x="13" y="4" width="7" height="7" rx="1.6"/><rect x="4" y="13" width="7" height="7" rx="1.6"/><rect x="13" y="13" width="7" height="7" rx="1.6"/>',
	list: '<path d="M4 7h16M4 12h16M4 17h16"/>',
	shield: '<path d="M12 3l7 3v5.5c0 4.5-3 7.5-7 9.5-4-2-7-5-7-9.5V6z"/><path d="M9 12l2 2 4-4"/>',
	home: '<path d="M4 11l8-7 8 7"/><path d="M6 10v9h12v-9"/>',
	play: '<circle cx="12" cy="12" r="8.5"/><path d="M10 8.5l6 3.5-6 3.5z"/>',
	external: '<path d="M14 4h6v6"/><path d="M20 4l-8 8"/><path d="M18 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4"/>',
	link: '<path d="M10 14a4 4 0 0 0 5.66 0l3-3a4 4 0 0 0-5.66-5.66l-1.5 1.5"/><path d="M14 10a4 4 0 0 0-5.66 0l-3 3a4 4 0 0 0 5.66 5.66l1.5-1.5"/>',
	alert: '<path d="M12 4l9 16H3z"/><path d="M12 10v4"/><circle cx="12" cy="17" r="0.9"/>',
	clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
	stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
	downloadCloud: '<path d="M7 15a4.5 4.5 0 1 1 1.2-8.84A5.5 5.5 0 0 1 19 8.5a3.5 3.5 0 0 1-.5 6.5"/><path d="M12 11v8"/><path d="M9 16l3 3 3-3"/>',
	eye: '<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="3"/>',
	undo: '<path d="M9 7L4 12l5 5"/><path d="M4 12h9a6 6 0 0 1 6 6v1"/>'
};

var LOGO = '<svg viewBox="0 0 32 32" fill="none" aria-hidden="true">'
	+ '<rect x="4" y="6" width="17" height="14" rx="3.2" fill="currentColor" opacity=".18"/>'
	+ '<rect x="9" y="11" width="19" height="15" rx="3.2" fill="currentColor" opacity=".34"/>'
	+ '<path d="M14.5 17.5l3-2 3 2-3 2z" fill="currentColor"/>'
	+ '<path d="M14.5 22l2.2 1.4" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>'
	+ '</svg>';

function esc(s) {
	return String(s == null ? '' : s).replace(/[&<>"']/g, function(c) {
		return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
	});
}

function icon(name, cls) {
	var p = ICON_PATHS[name] || ICON_PATHS.file;
	return '<svg class="fm-ico ' + esc(cls || '') + '" viewBox="0 0 24 24" fill="none" '
		+ 'stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" '
		+ 'aria-hidden="true">' + p + '</svg>';
}

function fmtBytes(n) {
	n = +n || 0;
	if (n < 1024) return n + ' B';
	if (n < 1048576) return (n / 1024).toFixed(1) + ' KB';
	if (n < 1073741824) return (n / 1048576).toFixed(1) + ' MB';
	return (n / 1073741824).toFixed(2) + ' GB';
}

function joinPath(dir, name) {
	return (dir === '/' ? '/' : dir.replace(/\/+$/, '') + '/') + name;
}

var ERROR_TEXT = {
	ERR_TOKEN: _('Your session expired. Reload the page and try again.'),
	ERR_PATH: _('That path is not valid.'),
	ERR_NAME: _('That name is not valid.'),
	ERR_EXISTS: _('An item with that name already exists.'),
	ERR_NOTFOUND: _('The item no longer exists.'),
	ERR_NOT_DIR: _('The folder does not exist.'),
	ERR_NOT_FILE: _('That item is not a file.'),
	ERR_READ: _('Reading failed. The file may be unreadable.'),
	ERR_WRITE: _('Writing failed. Check permissions and free space.'),
	ERR_CHMOD: _('Could not change permissions.'),
	ERR_TOO_LARGE: _('The file is too large for this action.'),
	ERR_EMPTY: _('The file is empty.'),
	ERR_BINARY: _('Binary files cannot be edited as text.'),
	ERR_OFFSET: _('Upload position was out of sync.'),
	ERR_SIZE: _('Uploaded size does not match the file size.'),
	ERR_SAME_DIR: _('Select items from one folder at a time.'),
	ERR_SELF: _('An item cannot be copied or moved inside itself.'),
	ERR_BUSY: _('Another installer is running. Wait for it to finish.'),
	ERR_UNSUPPORTED: _('This file type is not supported.'),
	ERR_IPK_DISABLED: _('ipk packages are not supported on this OpenWrt release.'),
	ERR_APK_DISABLED: _('apk packages are not supported on this OpenWrt release.'),
	ERR_NO_OPKG: _('opkg is not available on this system.'),
	ERR_NO_APK: _('apk is not available on this system.'),
	ERR_NO_DOWNLOADER: _('Install curl or wget to fetch from a URL.'),
	ERR_URL: _('Enter a valid http or https URL.'),
	ERR_ARGS: _('Arguments may only contain plain text characters.'),
	ERR_ARCHIVE: _('Could not create the archive.'),
	ERR_OP: _('That operation is not available here.'),
	ERR_DATA: _('The request contained invalid data.'),
	ERR_NETWORK: _('The router did not respond. Check the connection and try again.'),
	ERR_CANCELLED: _('Cancelled.')
};

function errText(j) {
	if (!j) return ERROR_TEXT.ERR_NETWORK;
	return ERROR_TEXT[j.code] || (j.error && String(j.error)) || ERROR_TEXT.ERR_NETWORK;
}

FileAssistantApp.prototype.apiUrl = function(ep, params) {
	var q = new URLSearchParams();
	if (params)
		Object.keys(params).forEach(function(k) {
			if (params[k] != null)
				q.set(k, params[k]);
		});
	q.set('token', L.env.token || '');
	return L.url('admin/system/fileassistant/api/' + ep) + '?' + q.toString();
};

FileAssistantApp.prototype.parseRes = function(res) {
	return res.text().then(function(t) {
		var j;
		try {
			j = JSON.parse(t);
		}
		catch (e) {
			j = { error: 'ERR_NETWORK', code: 'ERR_NETWORK' };
		}
		if (!res.ok && !j.code)
			j.code = j.error || ('HTTP ' + res.status);
		return j;
	});
};

FileAssistantApp.prototype.apiGet = function(ep, params) {
	return fetch(this.apiUrl(ep, params), { credentials: 'same-origin' }).then(this.parseRes);
};

FileAssistantApp.prototype.apiPost = function(ep, params, body, ctype) {
	var url = this.apiUrl(ep, params);
	return fetch(url, {
		method: 'POST',
		credentials: 'same-origin',
		headers: { 'Content-Type': ctype || 'application/x-www-form-urlencoded' },
		body: body || ''
	}).then(this.parseRes);
};

FileAssistantApp.prototype.apiPostRaw = function(ep, params, blob) {
	return fetch(this.apiUrl(ep, params), {
		method: 'POST',
		credentials: 'same-origin',
		headers: { 'Content-Type': 'application/octet-stream' },
		body: blob
	}).then(this.parseRes);
};

FileAssistantApp.prototype.apiForm = function(ep, fields) {
	return this.apiPost(ep, null, new URLSearchParams(fields).toString());
};

/* --------------------------------------------------------------------- */
/* theme                                                                  */
/* --------------------------------------------------------------------- */

function parseColor(v) {
	if (!v) return null;
	var m = v.match(/rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)(?:[,\s/]+([\d.]+))?/i);
	if (m) return { r: +m[1], g: +m[2], b: +m[3], a: m[4] === undefined ? 1 : +m[4] };
	m = v.match(/^#([0-9a-f]{6})$/i);
	if (m) {
		var n = parseInt(m[1], 16);
		return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255, a: 1 };
	}
	m = v.match(/^#([0-9a-f]{3})$/i);
	if (m) {
		var h = m[1];
		return { r: parseInt(h[0] + h[0], 16), g: parseInt(h[1] + h[1], 16), b: parseInt(h[2] + h[2], 16), a: 1 };
	}
	return null;
}

function relLum(c) {
	function f(v) {
		v /= 255;
		return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
	}
	return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

FileAssistantApp.prototype.detectTheme = function() {
	var el = document.documentElement;
	var body = document.body;
	var attrs = ['data-darkmode', 'data-argon-mode', 'data-theme', 'data-mode', 'data-bs-theme', 'data-color-mode'];
	for (var i = 0; i < attrs.length; i++) {
		var v = (el.getAttribute(attrs[i]) || (body && body.getAttribute(attrs[i])) || '').toLowerCase();
		if (v === 'dark' || v === 'true' || v === 'night')
			return 'dark';
		if (v === 'light' || v === 'false')
			return 'light';
	}
	var cls = ((el.className || '') + ' ' + (body ? body.className : '')).toLowerCase();
	if (/(^|\s)(dark|dark-mode|darkmode|theme-dark|dark-theme|night)(\s|$)/.test(cls))
		return 'dark';
	var bg = parseColor(body ? window.getComputedStyle(body).backgroundColor : '');
	if (!bg || bg.a < 0.5)
		bg = parseColor(window.getComputedStyle(el).backgroundColor);
	if (bg)
		return relLum(bg) < 0.35 ? 'dark' : 'light';
	if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches)
		return 'dark';
	return 'light';
};

FileAssistantApp.prototype.syncTheme = function() {
	if (!this.root) return;
	var theme = this.detectTheme();
	this.root.setAttribute('data-fm-theme', theme);
	var argon = elHasArgon();
	this.root.classList.toggle('fm-on-argon', argon);
};

function elHasArgon() {
	var el = document.documentElement;
	return el.hasAttribute('data-argon-mode') ||
		el.classList.contains('argon') ||
		(document.body && document.body.classList.contains('argon')) ||
		!!document.querySelector('header.bg-primary, .main-header.bg-primary, header.argon');
}

FileAssistantApp.prototype.bindTheme = function() {
	var self = this;
	this.syncTheme();
	var run = function() { self.syncTheme(); };
	var mo = null;
	if (window.MutationObserver) {
		mo = new MutationObserver(run);
		mo.observe(document.documentElement, { attributes: true, attributeFilter: ['class', 'style', 'data-darkmode', 'data-argon-mode', 'data-theme', 'data-mode', 'data-bs-theme', 'data-color-mode'] });
		if (document.body)
			mo.observe(document.body, { attributes: true, attributeFilter: ['class', 'style', 'data-theme', 'data-mode'] });
	}
	this.themeObserver = mo;
	var sq = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
	if (sq && sq.addEventListener)
		sq.addEventListener('change', run);
	this.timers.push(window.setInterval(run, 4000));
};

/* --------------------------------------------------------------------- */
/* build                                                                  */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.build = function() {
	var self = this;
	var S = this.S = {
		path: '/',
		home: '/',
		entries: [],
		viewEntries: [],
		selection: {},
		selectMode: false,
		searchMode: false,
		searchResults: null,
		view: 'list',
		showHidden: false,
		jump: true,
		sortBy: 'name',
		sortDesc: false,
		tab: 'files',
		caps: null,
		settings: null,
		transfers: [],
		ztasks: [],
		uploadChain: Promise.resolve(),
		cgiOk: null,
		installTimer: null,
		installOffset: 0,
		installState: null,
		loaded: false
	};
	this.S = S;

	var root = document.createElement('div');
	root.className = 'fm-app';
	root.setAttribute('data-fm-theme', 'light');
	this.root = root;

	var css = document.createElement('link');
	css.rel = 'stylesheet';
	css.href = L.resource('view/fileassistant/fileassistant.css') + '?v=2.1.0-r1';
	document.head.appendChild(css);

	root.innerHTML = ''
		+ '<div class="fm-shell">'
		+   '<header class="fm-head">'
		+     '<div class="fm-brand">'
		+       '<span class="fm-logo">' + LOGO + '</span>'
		+       '<span class="fm-brand-text">'
		+         '<span class="fm-brand-name">' + _('File Assistant') + '</span>'
		+         '<span class="fm-brand-sub">' + _('Files and installers') + '</span>'
		+       '</span>'
		+     '</div>'
		+     '<nav class="fm-tabs" role="tablist">'
		+       '<button type="button" class="fm-tab is-active" data-tab="files" role="tab" aria-selected="true">'
		+         icon('folder', 'fm-tab-ico') + '<span>' + _('Files') + '</span></button>'
		+       '<button type="button" class="fm-tab" data-tab="install" role="tab" aria-selected="false">'
		+         icon('package', 'fm-tab-ico') + '<span>' + _('Install') + '</span></button>'
		+     '</nav>'
		+     '<div class="fm-head-actions">'
		+       '<button type="button" class="fm-iconbtn" data-act="trash" title="' + _('Recycle bin') + '" aria-label="' + _('Recycle bin') + '">' + icon('trash') + '</button>'
		+       '<button type="button" class="fm-iconbtn" data-act="disk" title="' + _('Storage') + '" aria-label="' + _('Storage') + '">' + icon('disk') + '</button>'
		+       '<button type="button" class="fm-iconbtn" data-act="settings" title="' + _('Settings') + '" aria-label="' + _('Settings') + '">' + icon('settings') + '</button>'
		+       '<button type="button" class="fm-iconbtn" data-act="about" title="' + _('About') + '" aria-label="' + _('About') + '">' + icon('info') + '</button>'
		+     '</div>'
		+   '</header>'
		+   '<main class="fm-main">'
		+     '<section class="fm-pane fm-pane-files" role="tabpanel">'
		+       '<div class="fm-toolbar">'
		+         '<div class="fm-toolbar-main">'
		+           '<button type="button" class="fm-iconbtn" data-act="up" title="' + _('Up one level') + '" aria-label="' + _('Up one level') + '">' + icon('back') + '</button>'
		+           '<div class="fm-crumbs" data-role="crumbs"></div>'
		+           '<button type="button" class="fm-iconbtn" data-act="refresh" title="' + _('Refresh') + '" aria-label="' + _('Refresh') + '">' + icon('refresh') + '</button>'
		+         '</div>'
		+         '<div class="fm-toolbar-actions">'
		+           '<button type="button" class="fm-btn fm-btn-ghost" data-act="new">' + icon('folderPlus') + '<span>' + _('New') + '</span></button>'
		+           '<button type="button" class="fm-btn fm-btn-primary" data-act="upload">' + icon('upload') + '<span>' + _('Upload') + '</span></button>'
		+           '<button type="button" class="fm-iconbtn" data-act="search" title="' + _('Search') + '" aria-label="' + _('Search') + '">' + icon('search') + '</button>'
		+           '<button type="button" class="fm-iconbtn" data-act="sort" title="' + _('Sort') + '" aria-label="' + _('Sort') + '">' + icon('sort') + '</button>'
		+           '<button type="button" class="fm-iconbtn" data-act="view" title="' + _('View') + '" aria-label="' + _('View') + '"></button>'
		+           '<button type="button" class="fm-iconbtn" data-act="select" title="' + _('Select') + '" aria-label="' + _('Select') + '">' + icon('check') + '</button>'
		+         '</div>'
		+       '</div>'
		+       '<div class="fm-searchrow" hidden>'
		+         '<div class="fm-searchbox">' + icon('search') + '<input type="search" data-role="search" placeholder="' + _('Search in this folder') + '" autocomplete="off" spellcheck="false">'
		+         '<button type="button" class="fm-iconbtn" data-act="search-close" aria-label="' + _('Close') + '">' + icon('x') + '</button></div>'
		+       '</div>'
		+       '<div class="fm-storage" data-role="storage" hidden></div>'
		+       '<div class="fm-listwrap" data-role="listwrap">'
		+         '<div class="fm-listhead"><span class="fm-lh-name">' + _('Name') + '</span><span class="fm-lh-size">' + _('Size') + '</span><span class="fm-lh-date">' + _('Modified') + '</span><span class="fm-lh-actions"></span></div>'
		+         '<ul class="fm-list" data-role="list"></ul>'
		+         '<div class="fm-empty" data-role="empty" hidden></div>'
		+         '<div class="fm-loading" data-role="loading"><span></span><span></span><span></span></div>'
		+       '</div>'
		+       '<div class="fm-dropveil" data-role="dropveil" hidden><div class="fm-dropveil-inner">' + icon('uploadCloud') + '<strong>' + _('Drop files to upload') + '</strong><span>' + _('They will be saved to this folder.') + '</span></div></div>'
		+       '<input type="file" multiple hidden data-role="fileinput">'
		+     '</section>'
		+     '<section class="fm-pane fm-pane-install" role="tabpanel" hidden>'
		+       '<div class="fm-install">'
		+         '<div class="fm-install-hero">'
		+           '<div class="fm-install-title">'
		+             '<h2>' + _('Install a package or script') + '</h2>'
		+             '<p data-role="capsline">' + _('Reading system information…') + '</p>'
		+           '</div>'
		+           '<div class="fm-caps" data-role="caps"></div>'
		+         '</div>'
		+         '<div class="fm-install-grid">'
		+           '<div class="fm-drop" data-role="installdrop" tabindex="0" role="button">'
		+             '<span class="fm-drop-ico">' + icon('downloadCloud') + '</span>'
		+             '<strong>' + _('Drop an installer here') + '</strong>'
		+             '<span class="fm-drop-hint" data-role="accepthint">' + _('or choose a file from this device') + '</span>'
		+             '<button type="button" class="fm-btn fm-btn-primary" data-act="install-choose">' + _('Choose file') + '</button>'
		+           '</div>'
		+           '<div class="fm-fetch">'
		+             '<label class="fm-label" for="fm-fetch-url">' + _('Fetch from URL') + '</label>'
		+             '<div class="fm-inputrow"><input id="fm-fetch-url" type="url" data-role="fetchurl" placeholder="https://example.com/installer.run" autocomplete="off" spellcheck="false">'
		+               '<button type="button" class="fm-btn fm-btn-ghost" data-act="install-fetch">' + _('Fetch and run') + '</button></div>'
		+             '<label class="fm-label" for="fm-fetch-args">' + _('Arguments') + ' <span class="fm-muted">(' + _('optional') + ')</span></label>'
		+             '<input id="fm-fetch-args" type="text" data-role="fetchargs" placeholder="--quiet" autocomplete="off" spellcheck="false">'
		+           '</div>'
		+         '</div>'
		+         '<div class="fm-warn">' + icon('shield') + '<span>' + _('Installers run with full root privileges. Only install files you trust.') + '</span></div>'
		+         '<div class="fm-logcard">'
		+           '<div class="fm-loghead">'
		+             '<span class="fm-logtitle">' + icon('script') + '<span>' + _('Output') + '</span></span>'
		+             '<span class="fm-logstate" data-role="logstate" hidden></span>'
		+             '<span class="fm-logactions">'
		+               '<button type="button" class="fm-btn fm-btn-ghost fm-btn-sm" data-act="install-cancel" hidden>' + icon('stop') + '<span>' + _('Cancel') + '</span></button>'
		+               '<button type="button" class="fm-btn fm-btn-ghost fm-btn-sm" data-act="install-clean" hidden>' + _('Clean') + '</button>'
		+             '</span>'
		+           '</div>'
		+           '<pre class="fm-log" data-role="log"></pre>'
		+         '</div>'
		+       '</div>'
		+     '</section>'
		+   '</main>'
		+ '</div>'
		+ '<div class="fm-selectionbar" data-role="selectionbar" hidden></div>'
		+ '<div class="fm-activity" data-role="activity" hidden></div>'
		+ '<div class="fm-overlays" data-role="overlays"></div>'
		+ '<div class="fm-toasts" data-role="toasts" aria-live="polite"></div>';

	this.UI = {
		list: root.querySelector('[data-role="list"]'),
		listwrap: root.querySelector('[data-role="listwrap"]'),
		crumbs: root.querySelector('[data-role="crumbs"]'),
		storage: root.querySelector('[data-role="storage"]'),
		empty: root.querySelector('[data-role="empty"]'),
		loading: root.querySelector('[data-role="loading"]'),
		selectionbar: root.querySelector('[data-role="selectionbar"]'),
		activity: root.querySelector('[data-role="activity"]'),
		overlays: root.querySelector('[data-role="overlays"]'),
		toasts: root.querySelector('[data-role="toasts"]'),
		fileinput: root.querySelector('[data-role="fileinput"]'),
		searchrow: root.querySelector('.fm-searchrow'),
		searchinput: root.querySelector('[data-role="search"]'),
		caps: root.querySelector('[data-role="caps"]'),
		capsline: root.querySelector('[data-role="capsline"]'),
		accepthint: root.querySelector('[data-role="accepthint"]'),
		installdrop: root.querySelector('[data-role="installdrop"]'),
		installfileinput: null,
		log: root.querySelector('[data-role="log"]'),
		logstate: root.querySelector('[data-role="logstate"]'),
		fetchurl: root.querySelector('[data-role="fetchurl"]'),
		fetchargs: root.querySelector('[data-role="fetchargs"]')
	};

	root.querySelector('[data-act="view"]').innerHTML = icon(S.view === 'grid' ? 'list' : 'grid');

	root.addEventListener('click', function(ev) { self.onClick(ev); });
	root.addEventListener('keydown', function(ev) {
		if (ev.key === 'Enter' || ev.key === ' ') {
			var t = ev.target;
			if (t && t.classList && t.classList.contains('fm-row')) {
				ev.preventDefault();
				self.activateIndex(+t.getAttribute('data-i'));
			}
		}
	});

	this.UI.list.addEventListener('click', function(ev) { self.onListClick(ev); });
	this.UI.list.addEventListener('dblclick', function(ev) { self.onListDblClick(ev); });
	this.bindLongPress(this.UI.list);
	this.bindDropTarget(root.querySelector('.fm-pane-files'), 'file', root.querySelector('[data-role="dropveil"]'));
	this.bindDropTarget(this.UI.installdrop, 'install', null);

	this.UI.fileinput.addEventListener('change', function() {
		self.enqueueFiles(this.files, 'file');
		this.value = '';
	});

	this.UI.searchinput.addEventListener('keydown', function(ev) {
		if (ev.key === 'Enter')
			self.runSearch(this.value);
		if (ev.key === 'Escape')
			self.closeSearch();
	});

	this.bindTheme();
	this.init().catch(function(err) {
		self.toast(errText(err), 'error');
	});

	return root;
};

FileAssistantApp.prototype.timer = function(fn, ms) {
	var id = window.setInterval(fn, ms);
	this.timers.push(id);
	return id;
};

FileAssistantApp.prototype.destroy = function() {
	this.timers.forEach(function(id) { window.clearInterval(id); });
	this.timers = [];
	if (this.themeObserver) {
		this.themeObserver.disconnect();
		this.themeObserver = null;
	}
	if (this.S && this.S.installTimer) {
		window.clearInterval(this.S.installTimer);
		this.S.installTimer = null;
	}
};

/* --------------------------------------------------------------------- */
/* init / data                                                           */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.init = function() {
	var self = this;
	var S = this.S;
	return this.apiGet('settings').then(function(j) {
		if (j.settings) {
			S.settings = j.settings;
			S.home = j.settings.home || '/';
			S.showHidden = !!j.settings.showHidden;
			S.jump = !!j.settings.jump;
			S.view = j.settings.view === 'grid' ? 'grid' : 'list';
			S.sortBy = j.settings.sortBy || 'name';
			S.sortDesc = !!j.settings.sortDesc;
		}
		return self.apiGet('capabilities');
	}).then(function(j) {
		S.caps = j;
		self.renderCaps();
		self.updateViewButton();
		return self.loadDir(S.home, { initial: true });
	}).then(function() {
		S.loaded = true;
		self.timer(function() { self.refreshStat(); }, 30000);
		self.timer(function() { self.pollTasks(); }, 1200);
	});
};

FileAssistantApp.prototype.loadDir = function(path, opts) {
	var self = this;
	var S = this.S;
	S.searchMode = false;
	S.searchResults = null;
	S.selection = {};
	this.UI.searchrow.hidden = true;
	if (!opts || !opts.silent) {
		this.UI.loading.hidden = false;
		this.UI.empty.hidden = true;
	}
	return this.apiGet('list', { path: path }).then(function(j) {
		self.UI.loading.hidden = true;
		if (j.error) {
			if (!opts || !opts.silent) self.toast(errText(j), 'error');
			return;
		}
		S.path = j.path;
		S.entries = (j.entries || []).map(function(e) {
			e.path = joinPath(j.path, e.name);
			return e;
		});
		S.truncated = !!j.truncated;
		self.renderCrumbs();
		self.renderList();
		self.renderSelection();
		self.refreshStat();
		if (self.UI.searchinput.value)
			self.UI.searchinput.value = '';
	});
};

FileAssistantApp.prototype.refreshStat = function() {
	var self = this;
	return this.apiGet('stat', { path: this.S.path }).then(function(j) {
		if (j.error) return;
		var pct = Math.max(0, Math.min(100, +j.percent || 0));
		self.UI.storage.hidden = false;
		self.UI.storage.innerHTML = ''
			+ '<div class="fm-ruler" role="img" aria-label="' + esc(_('Storage usage') + ': ' + j.percent + '%') + '">'
			+   '<span class="fm-ruler-used" style="width:' + pct + '%"></span>'
			+ '</div>'
			+ '<div class="fm-ruler-meta"><span><strong>' + esc(j.used_fmt) + '</strong> ' + _('used') + '</span>'
			+   '<span>' + esc(j.available_fmt) + ' ' + _('free') + '</span><span>' + esc(j.total_fmt) + ' ' + _('total') + '</span></div>';
	});
};

/* --------------------------------------------------------------------- */
/* rendering                                                             */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.renderCrumbs = function() {
	var S = this.S;
	var parts = S.path === '/' ? [] : S.path.split('/').filter(Boolean);
	var html = '<button type="button" class="fm-crumb' + (parts.length ? '' : ' is-current') + '" data-crumb="/">' + icon('home') + '<span>/</span></button>';
	var acc = '';
	parts.forEach(function(p, i) {
		acc += '/' + p;
		html += icon('chevronRight', 'fm-crumb-sep');
		html += '<button type="button" class="fm-crumb' + (i === parts.length - 1 ? ' is-current' : '') + '" data-crumb="' + esc(acc) + '">' + esc(p) + '</button>';
	});
	this.UI.crumbs.innerHTML = html;
	var cur = this.UI.crumbs.querySelector('.is-current');
	if (cur && cur.scrollIntoView)
		cur.scrollIntoView({ block: 'nearest', inline: 'end' });
};

FileAssistantApp.prototype.visibleEntries = function() {
	var S = this.S;
	var list = S.searchMode && S.searchResults ? S.searchResults : S.entries;
	var out = list.filter(function(e) {
		return S.showHidden || e.name.charAt(0) !== '.';
	});
	var by = S.sortBy, desc = S.sortDesc ? -1 : 1;
	out.sort(function(a, b) {
		if (a.type !== b.type) return a.type === 'dir' ? -1 : 1;
		var r = 0;
		if (by === 'size') r = (+a.size || 0) - (+b.size || 0);
		else if (by === 'mtime') r = (+a.mtime || 0) - (+b.mtime || 0);
		if (r === 0) r = a.name.toLowerCase() < b.name.toLowerCase() ? -1 : (a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0);
		return r * desc;
	});
	return out;
};

FileAssistantApp.prototype.renderList = function() {
	var self = this;
	var S = this.S;
	var entries = this.visibleEntries();
	S.viewEntries = entries;
	var grid = S.view === 'grid';
	this.UI.listwrap.classList.toggle('is-grid', grid);
	this.UI.listwrap.classList.toggle('is-selecting', S.selectMode);

	if (!entries.length) {
		this.UI.list.innerHTML = '';
		this.UI.empty.hidden = false;
		if (S.searchMode) {
			this.UI.empty.innerHTML = '<span class="fm-empty-ico">' + icon('search') + '</span>'
				+ '<strong>' + _('No matching files') + '</strong>'
				+ '<span>' + _('Try a shorter name or search in another folder.') + '</span>';
		}
		else {
			this.UI.empty.innerHTML = '<span class="fm-empty-ico">' + icon('folder') + '</span>'
				+ '<strong>' + _('This folder is empty') + '</strong>'
				+ '<span>' + _('Upload a file, or create a folder to get started.') + '</span>'
				+ '<button type="button" class="fm-btn fm-btn-primary" data-act="upload">' + icon('upload') + '<span>' + _('Upload') + '</span></button>';
		}
		return;
	}

	this.UI.empty.hidden = true;
	var html = entries.map(function(e, i) {
		var sel = !!S.selection[e.path];
		var iconName = e.type === 'dir' ? 'folder' : (e.icon || 'file');
		var cls = 'fm-row' + (sel ? ' is-selected' : '') + (e.link ? ' is-link' : '');
		return ''
			+ '<li class="' + cls + '" data-i="' + i + '" data-type="' + esc(e.type) + '" tabindex="0">'
			+   (S.selectMode ? '<span class="fm-check" aria-hidden="true">' + (sel ? icon('check') : '') + '</span>' : '')
			+   '<span class="fm-tile fm-tile-' + esc(iconName) + '">' + icon(iconName) + '</span>'
			+   '<span class="fm-cell">'
			+     '<span class="fm-name">' + esc(e.name) + (e.link ? '<span class="fm-linkbadge">' + icon('link') + '</span>' : '') + '</span>'
			+     '<span class="fm-meta">' + esc(e.size_fmt || '') + (e.size_fmt ? ' · ' : '') + esc(e.mtime_fmt || '') + '</span>'
			+   '</span>'
			+   '<span class="fm-size">' + esc(e.size_fmt || '') + '</span>'
			+   '<span class="fm-date">' + esc(e.mtime_fmt || '') + '</span>'
			+   '<button type="button" class="fm-dots" data-dots="' + i + '" aria-label="' + _('Actions') + '">' + icon('dots') + '</button>'
			+ '</li>';
	}).join('');

	if (S.truncated && !S.searchMode)
		html += '<li class="fm-row fm-row-note">' + _('Showing the first 5000 items only.') + '</li>';

	this.UI.list.innerHTML = html;
};

FileAssistantApp.prototype.renderSelection = function() {
	var S = this.S;
	var bar = this.UI.selectionbar;
	var paths = Object.keys(S.selection);
	bar.hidden = !S.selectMode;
	this.root.classList.toggle('has-selection', S.selectMode);
	if (!S.selectMode) {
		bar.innerHTML = '';
		return;
	}
	bar.innerHTML = ''
		+ '<span class="fm-selcount">' + (paths.length ? paths.length + ' ' + (paths.length === 1 ? _('item') : _('items')) : _('Select items')) + '</span>'
		+ '<span class="fm-selactions">'
		+   '<button type="button" class="fm-btn fm-btn-ghost fm-btn-sm" data-act="sel-all">' + _('Select all') + '</button>'
		+   '<button type="button" class="fm-iconbtn" data-act="sel-download" title="' + _('Download') + '" aria-label="' + _('Download') + '">' + icon('download') + '</button>'
		+   '<button type="button" class="fm-iconbtn" data-act="sel-compress" title="' + _('Compress') + '" aria-label="' + _('Compress') + '">' + icon('archive') + '</button>'
		+   '<button type="button" class="fm-iconbtn" data-act="sel-copy" title="' + _('Copy') + '" aria-label="' + _('Copy') + '">' + icon('copy') + '</button>'
		+   '<button type="button" class="fm-iconbtn" data-act="sel-move" title="' + _('Move') + '" aria-label="' + _('Move') + '">' + icon('move') + '</button>'
		+   '<button type="button" class="fm-iconbtn fm-iconbtn-danger" data-act="sel-delete" title="' + _('Delete') + '" aria-label="' + _('Delete') + '">' + icon('trash') + '</button>'
		+   '<button type="button" class="fm-btn fm-btn-ghost fm-btn-sm" data-act="sel-cancel">' + _('Done') + '</button>'
		+ '</span>';
	bar.querySelectorAll('button[data-act^="sel-"]').forEach(function(b) {
		var act = b.getAttribute('data-act').replace(/^sel-/, '');
		if (act !== 'all' && act !== 'cancel')
			b.disabled = paths.length === 0;
	});
};

FileAssistantApp.prototype.renderCaps = function() {
	var caps = this.S.caps || {};
	var era = caps.era || 'unknown';
	var badge = era === 'apk' ? _('apk release') : (era === 'ipk' ? _('opkg release') : _('Unknown release'));
	var rel = caps.release ? String(caps.release) : _('Unknown version');
	this.UI.capsline.textContent = rel + ' · ' + badge;
	var chips = '<span class="fm-chip' + (caps.ipk ? '' : ' is-off') + '" ' + (caps.ipk ? '' : 'hidden') + '>' + icon('package') + 'ipk</span>'
		+ '<span class="fm-chip' + (caps.apk ? '' : ' is-off') + '" ' + (caps.apk ? '' : 'hidden') + '>' + icon('package') + 'apk</span>'
		+ '<span class="fm-chip">' + icon('script') + 'sh / run</span>';
	this.UI.caps.innerHTML = chips;
	var accepted = ['sh', 'run'];
	if (caps.ipk) accepted.push('ipk');
	if (caps.apk) accepted.push('apk');
	this.UI.accepthint.textContent = _('Accepted files:') + ' ' + accepted.map(function(a) { return '.' + a; }).join(', ');
	this.acceptedExts = accepted;
};

FileAssistantApp.prototype.updateViewButton = function() {
	var btn = this.root.querySelector('[data-act="view"]');
	if (btn) btn.innerHTML = icon(this.S.view === 'grid' ? 'list' : 'grid');
};

/* --------------------------------------------------------------------- */
/* events                                                                */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.onClick = function(ev) {
	var tab = ev.target.closest('[data-tab]');
	if (tab) { this.switchTab(tab.getAttribute('data-tab')); return; }
	var crumb = ev.target.closest('[data-crumb]');
	if (crumb) { this.loadDir(crumb.getAttribute('data-crumb')); return; }
	var btn = ev.target.closest('[data-act]');
	if (!btn || btn.disabled) return;
	var act = btn.getAttribute('data-act');
	var self = this;
	switch (act) {
		case 'up':
			if (this.S.path !== '/') this.loadDir(this.S.path.replace(/\/[^/]+$/, '') || '/');
			break;
		case 'refresh': this.loadDir(this.S.path, { silent: true }); break;
		case 'new': this.newMenu(); break;
		case 'upload': this.UI.fileinput.click(); break;
		case 'search': this.toggleSearch(); break;
		case 'search-close': this.closeSearch(); break;
		case 'sort': this.sortMenu(); break;
		case 'view':
			this.S.view = this.S.view === 'grid' ? 'list' : 'grid';
			this.updateViewButton();
			this.renderList();
			this.saveSettings({ view: this.S.view });
			break;
		case 'select':
			this.S.selectMode = !this.S.selectMode;
			this.S.selection = {};
			this.renderList();
			this.renderSelection();
			break;
		case 'sel-all':
			var all = this.visibleEntries();
			var every = all.length && all.every(function(e) { return self.S.selection[e.path]; });
			self.S.selection = {};
			if (!every) all.forEach(function(e) { self.S.selection[e.path] = true; });
			self.renderList();
			self.renderSelection();
			break;
		case 'sel-cancel':
			this.S.selectMode = false;
			this.S.selection = {};
			this.renderList();
			this.renderSelection();
			break;
		case 'sel-download': this.downloadSelection(); break;
		case 'sel-compress': this.compressSelection(); break;
		case 'sel-copy': this.transferSelection('copy'); break;
		case 'sel-move': this.transferSelection('move'); break;
		case 'sel-delete': this.deleteSelection(); break;
		case 'disk': this.showStorage(); break;
		case 'trash': this.showTrash(); break;
		case 'settings': this.showSettings(); break;
		case 'about': this.showAbout(); break;
		case 'install-choose': this.chooseInstaller(); break;
		case 'install-fetch': this.fetchInstaller(); break;
		case 'install-cancel': this.cancelInstall(); break;
		case 'install-clean': this.cleanInstall(); break;
	}
};

FileAssistantApp.prototype.onListClick = function(ev) {
	var dots = ev.target.closest('[data-dots]');
	var S = this.S;
	if (dots) {
		ev.stopPropagation();
		var idx = +dots.getAttribute('data-dots');
		var entry = S.viewEntries[idx];
		if (entry) this.entryMenu(entry);
		return;
	}
	var row = ev.target.closest('.fm-row');
	if (!row) return;
	var i = +row.getAttribute('data-i');
	var e = S.viewEntries[i];
	if (!e) return;
	if (S.selectMode) {
		if (S.selection[e.path]) delete S.selection[e.path];
		else S.selection[e.path] = true;
		this.renderList();
		this.renderSelection();
		return;
	}
	this.activateEntry(e);
};

FileAssistantApp.prototype.onListDblClick = function(ev) {
	if (this.S.selectMode || this.S.jump) return;
	var row = ev.target.closest('.fm-row');
	if (!row) return;
	var e = this.S.viewEntries[+row.getAttribute('data-i')];
	if (e) this.activateEntry(e);
};

FileAssistantApp.prototype.activateEntry = function(e) {
	if (e.type === 'dir') {
		this.loadDir(e.path);
		return;
	}
	this.preview(e);
};

FileAssistantApp.prototype.activateIndex = function(i) {
	var e = this.S.viewEntries[i];
	if (!e) return;
	if (this.S.selectMode) {
		if (this.S.selection[e.path]) delete this.S.selection[e.path];
		else this.S.selection[e.path] = true;
		this.renderList();
		this.renderSelection();
	}
	else this.activateEntry(e);
};

FileAssistantApp.prototype.bindLongPress = function(node) {
	var self = this;
	var timer = null;
	node.addEventListener('pointerdown', function(ev) {
		var row = ev.target.closest('.fm-row');
		if (!row || ev.pointerType === 'mouse') return;
		timer = window.setTimeout(function() {
			timer = null;
			var e = self.S.viewEntries[+row.getAttribute('data-i')];
			if (e) { if (navigator.vibrate) navigator.vibrate(12); self.entryMenu(e); }
		}, 520);
	});
	['pointerup', 'pointercancel', 'pointermove', 'scroll'].forEach(function(t) {
		node.addEventListener(t, function() {
			if (timer) { window.clearTimeout(timer); timer = null; }
		}, true);
	});
};

FileAssistantApp.prototype.bindDropTarget = function(pane, kind, veil) {
	var self = this;
	if (!pane) return;
	var depth = 0;
	function show(on) {
		if (veil) veil.hidden = !on;
	}
	pane.addEventListener('dragenter', function(ev) {
		ev.preventDefault();
		depth++;
		show(true);
	});
	pane.addEventListener('dragover', function(ev) { ev.preventDefault(); });
	pane.addEventListener('dragleave', function() {
		depth = Math.max(0, depth - 1);
		if (!depth) show(false);
	});
	pane.addEventListener('drop', function(ev) {
		ev.preventDefault();
		depth = 0;
		show(false);
		if (ev.dataTransfer && ev.dataTransfer.files && ev.dataTransfer.files.length)
			self.enqueueFiles(ev.dataTransfer.files, kind);
	});
};

FileAssistantApp.prototype.switchTab = function(tab) {
	var S = this.S;
	if (S.tab === tab) return;
	S.tab = tab;
	this.root.querySelectorAll('.fm-tab').forEach(function(b) {
		var on = b.getAttribute('data-tab') === tab;
		b.classList.toggle('is-active', on);
		b.setAttribute('aria-selected', on ? 'true' : 'false');
	});
	this.root.querySelector('.fm-pane-files').hidden = tab !== 'files';
	this.root.querySelector('.fm-pane-install').hidden = tab !== 'install';
	if (tab === 'install') this.syncInstall();
};

FileAssistantApp.prototype.toggleSearch = function() {
	var row = this.UI.searchrow;
	row.hidden = !row.hidden;
	if (!row.hidden) this.UI.searchinput.focus();
};

FileAssistantApp.prototype.closeSearch = function() {
	this.UI.searchrow.hidden = true;
	this.UI.searchinput.value = '';
	if (this.S.searchMode)
		this.loadDir(this.S.path, { silent: true });
};

FileAssistantApp.prototype.runSearch = function(q) {
	var self = this;
	q = (q || '').trim();
	if (q === '') return;
	this.apiGet('search', { path: this.S.path, q: q }).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		self.S.searchMode = true;
		self.S.searchResults = (j.results || []).map(function(e) { return e; });
		self.S.selection = {};
		self.UI.crumbs.innerHTML = '<span class="fm-searchlabel">' + icon('search') + esc(_('Results for') + ' “' + q + '” ' + _('in') + ' ' + self.S.path) + '</span>';
		self.renderList();
		self.renderSelection();
		if (j.truncated) self.toast(_('Showing the first 500 results only.'));
	});
};

/* --------------------------------------------------------------------- */
/* actions                                                               */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.joinCwd = function(name) {
	return joinPath(this.S.path, name);
};

FileAssistantApp.prototype.newMenu = function() {
	var self = this;
	this.sheet(_('Create'), [
		{ icon: 'folderPlus', label: _('New folder'), run: function() { self.newItem(true); } },
		{ icon: 'filePlus', label: _('New file'), run: function() { self.newItem(false); } }
	]);
};

FileAssistantApp.prototype.newItem = function(isDir) {
	var self = this;
	this.prompt({
		title: isDir ? _('New folder') : _('New file'),
		label: _('Name'),
		placeholder: isDir ? _('Folder name') : _('File name'),
		ok: _('Create')
	}).then(function(name) {
		if (!name) return;
		return self.apiForm(isDir ? 'mkdir' : 'mkfile', { path: self.S.path, name: name }).then(function(j) {
			if (j.error) { self.toast(errText(j), 'error'); return; }
			self.toast(isDir ? _('Folder created.') : _('File created.'));
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

FileAssistantApp.prototype.renameEntry = function(e) {
	var self = this;
	this.prompt({
		title: _('Rename'),
		label: _('New name'),
		value: e.name,
		ok: _('Rename')
	}).then(function(name) {
		if (!name || name === e.name) return;
		return self.apiForm('rename', { path: e.path, new: name }).then(function(j) {
			if (j.error) { self.toast(errText(j), 'error'); return; }
			self.toast(_('Renamed.'));
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

FileAssistantApp.prototype.deleteEntry = function(e) {
	var self = this;
	this.confirm({
		title: _('Delete'),
		message: _('Move') + ' “' + e.name + '” ' + _('to the recycle bin?'),
		ok: _('Delete'),
		danger: true
	}).then(function(yes) {
		if (!yes) return;
		self.startZtask('delete', [e.path], _('Deleting'));
	});
};

FileAssistantApp.prototype.deleteSelection = function() {
	var self = this;
	var paths = Object.keys(this.S.selection);
	if (!paths.length) return;
	this.confirm({
		title: _('Delete'),
		message: _('Move') + ' ' + paths.length + ' ' + (paths.length === 1 ? _('item') : _('items')) + ' ' + _('to the recycle bin?'),
		ok: _('Delete'),
		danger: true
	}).then(function(yes) {
		if (!yes) return;
		self.S.selectMode = false;
		self.S.selection = {};
		self.renderSelection();
		self.startZtask('delete', paths, _('Deleting'));
	});
};

FileAssistantApp.prototype.startZtask = function(op, paths, label) {
	var self = this;
	var groups = [], cur = [], len = 0;
	paths.forEach(function(p) {
		if (cur.length >= 200 || len + p.length + 2 > 20000) {
			if (cur.length) groups.push(cur);
			cur = [];
			len = 0;
		}
		cur.push(p);
		len += p.length + 2;
	});
	if (cur.length) groups.push(cur);
	if (op === 'compress' && groups.length > 1) {
		this.toast(_('Too many items for one archive. Select fewer files.'), 'error');
		return Promise.resolve();
	}
	var chain = Promise.resolve();
	groups.forEach(function(g) {
		chain = chain.then(function() {
			return self.apiForm('ztask_start', { op: op, paths: g.join('\n') }).then(function(j) {
				if (j.error) { self.toast(errText(j), 'error'); return; }
				self.S.ztasks.push({ id: j.task, op: op, label: label || op, done: 0, total: -1, state: 'running', out: j.out });
				self.renderActivity();
			});
		});
	});
	return chain.then(function() { self.pollTasks(); });
};

FileAssistantApp.prototype.pollTasks = function() {
	var self = this;
	if (!this.S.ztasks.length) return;
	this.S.ztasks.slice().forEach(function(t) {
		if (t.state !== 'running') return;
		self.apiGet('ztask_status', { task: t.id }).then(function(j) {
			if (j.error) return;
			t.done = j.done;
			t.total = j.total;
			t.state = j.state;
			t.msg = j.msg;
			if (j.state === 'done') {
				self.toast((t.op === 'delete' ? _('Deleted.') : (t.op === 'compress' ? _('Archive created.') : _('Extracted.'))));
				self.loadDir(self.S.path, { silent: true });
			}
			else if (j.state === 'error') {
				self.toast(j.msg ? j.msg : _('The task failed.'), 'error');
			}
			self.renderActivity();
		});
	});
};

FileAssistantApp.prototype.compressSelection = function() {
	var paths = Object.keys(this.S.selection);
	if (!paths.length) return;
	this.S.selection = {};
	this.S.selectMode = false;
	this.renderSelection();
	this.startZtask('compress', paths, _('Compressing'));
};

FileAssistantApp.prototype.extractEntry = function(e) {
	this.startZtask('extract', [e.path], _('Extracting'));
};

FileAssistantApp.prototype.compressEntry = function(e) {
	this.startZtask('compress', [e.path], _('Compressing'));
};

FileAssistantApp.prototype.downloadSelection = function() {
	var paths = Object.keys(this.S.selection);
	if (!paths.length) return;
	if (paths.length > 200) {
		this.toast(_('Select up to 200 items at a time.'), 'error');
		return;
	}
	if (paths.join('\n').length > 2000) {
		this.toast(_('The selection is too large for one download. Select fewer items.'), 'error');
		return;
	}
	var url = this.apiUrl('zipdl', { paths: paths.join('\n') });
	window.location.href = url;
};

FileAssistantApp.prototype.downloadEntry = function(e) {
	window.location.href = this.apiUrl('download', { path: e.path });
};

FileAssistantApp.prototype.transferSelection = function(mode) {
	var self = this;
	var paths = Object.keys(this.S.selection);
	if (!paths.length) return;
	this.pickFolder(_('Choose destination')).then(function(dest) {
		if (dest == null) return;
		var chain = Promise.resolve();
		paths.forEach(function(p) {
			chain = chain.then(function() {
				var name = p.replace(/^.*\//, '');
				if (mode === 'copy')
					return self.apiForm('copy', { src: p, dest: joinPath(dest, name) });
				return self.apiForm('move', { path: p, dest: dest });
			}).then(function(j) {
				if (j.error) self.toast(errText(j), 'error');
			});
		});
		return chain.then(function() {
			self.toast(mode === 'copy' ? _('Copied.') : _('Moved.'));
			self.S.selectMode = false;
			self.S.selection = {};
			self.renderSelection();
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

FileAssistantApp.prototype.copyEntry = function(e) {
	var self = this;
	this.pickFolder(_('Copy to')).then(function(dest) {
		if (dest == null) return;
		self.apiForm('copy', { src: e.path, dest: joinPath(dest, e.name) }).then(function(j) {
			if (j.error) { self.toast(errText(j), 'error'); return; }
			self.toast(_('Copied.'));
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

FileAssistantApp.prototype.moveEntry = function(e) {
	var self = this;
	this.pickFolder(_('Move to')).then(function(dest) {
		if (dest == null) return;
		self.apiForm('move', { path: e.path, dest: dest }).then(function(j) {
			if (j.error) { self.toast(errText(j), 'error'); return; }
			self.toast(_('Moved.'));
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

FileAssistantApp.prototype.makeSymlink = function(e) {
	var self = this;
	this.prompt({
		title: _('Create link'),
		label: _('Link name'),
		value: e.name + ' ' + _('link'),
		ok: _('Create')
	}).then(function(name) {
		if (!name) return;
		return self.apiForm('symlink', { path: e.path, name: name }).then(function(j) {
			if (j.error) { self.toast(errText(j), 'error'); return; }
			self.toast(_('Link created.'));
			self.loadDir(self.S.path, { silent: true });
		});
	});
};

/* --------------------------------------------------------------------- */
/* menus and dialogs                                                     */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.entryMenu = function(e) {
	var self = this;
	var isDir = e.type === 'dir';
	var archive = /\.(tar|tar\.gz|tgz|tar\.bz2|tar\.xz|txz|zip|gz|rar)$/i.test(e.name);
	var text = /\.(txt|log|md|conf|cfg|ini|sh|py|lua|js|json|html|htm|css|xml|yaml|yml|uci)$/i.test(e.name);
	var items = [];
	if (isDir) items.push({ icon: 'folder', label: _('Open'), run: function() { self.loadDir(e.path); } });
	else {
		items.push({ icon: 'eye', label: _('Preview'), run: function() { self.preview(e); } });
		if (text) items.push({ icon: 'edit', label: _('Edit'), run: function() { self.editFile(e); } });
		items.push({ icon: 'download', label: _('Download'), run: function() { self.downloadEntry(e); } });
	}
	if (archive) items.push({ icon: 'archive', label: _('Extract'), run: function() { self.extractEntry(e); } });
	else items.push({ icon: 'archive', label: _('Compress'), run: function() { self.compressEntry(e); } });
	items.push({ icon: 'edit', label: _('Rename'), run: function() { self.renameEntry(e); } });
	items.push({ icon: 'copy', label: _('Copy'), run: function() { self.copyEntry(e); } });
	items.push({ icon: 'move', label: _('Move'), run: function() { self.moveEntry(e); } });
	items.push({ icon: 'link', label: _('Create link'), run: function() { self.makeSymlink(e); } });
	items.push({ icon: 'shield', label: _('Permissions'), run: function() { self.permissions(e); } });
	items.push({ icon: 'info', label: _('Info'), run: function() { self.showInfo(e); } });
	items.push({ icon: 'trash', label: _('Delete'), danger: true, run: function() { self.deleteEntry(e); } });
	this.sheet(e.name, items);
};

FileAssistantApp.prototype.sortMenu = function() {
	var self = this;
	var S = this.S;
	function toggle(value) {
		if (S.sortBy === value) S.sortDesc = !S.sortDesc;
		else { S.sortBy = value; S.sortDesc = false; }
		self.saveSettings({ sortBy: S.sortBy, sortDesc: S.sortDesc });
		self.renderList();
		self.sortMenu();
	}
	this.sheet(_('Sort by'), [
		{ icon: 'text', label: _('Name') + (S.sortBy === 'name' ? (S.sortDesc ? ' ↓' : ' ↑') : ''), run: function() { toggle('name'); } },
		{ icon: 'file', label: _('Size') + (S.sortBy === 'size' ? (S.sortDesc ? ' ↓' : ' ↑') : ''), run: function() { toggle('size'); } },
		{ icon: 'clock', label: _('Modified') + (S.sortBy === 'mtime' ? (S.sortDesc ? ' ↓' : ' ↑') : ''), run: function() { toggle('mtime'); } }
	]);
};

FileAssistantApp.prototype.overlay = function(html, opts) {
	var self = this;
	opts = opts || {};
	var wrap = document.createElement('div');
	wrap.className = 'fm-overlay' + (opts.sheet ? ' fm-overlay-sheet' : '');
	wrap.innerHTML = '<div class="fm-scrim"></div><div class="fm-dialog" role="dialog" aria-modal="true">' + html + '</div>';
	var dialog = wrap.querySelector('.fm-dialog');
	var close = function() {
		wrap.classList.remove('is-open');
		window.setTimeout(function() {
			if (wrap.parentNode) wrap.parentNode.removeChild(wrap);
		}, 180);
		if (opts.onClose) opts.onClose();
	};
	wrap.querySelector('.fm-scrim').addEventListener('click', close);
	wrap.addEventListener('keydown', function(ev) {
		if (ev.key === 'Escape') { ev.preventDefault(); close(); }
	});
	wrap._close = close;
	this.UI.overlays.appendChild(wrap);
	window.requestAnimationFrame(function() { wrap.classList.add('is-open'); });
	return { wrap: wrap, dialog: dialog, close: close };
};

FileAssistantApp.prototype.sheet = function(title, items) {
	var self = this;
	var html = '<div class="fm-sheet-head"><span class="fm-sheet-title">' + esc(title) + '</span>'
		+ '<button type="button" class="fm-iconbtn" data-close="1" aria-label="' + _('Close') + '">' + icon('x') + '</button></div>'
		+ '<div class="fm-sheet-list">' + items.map(function(it, i) {
			return '<button type="button" class="fm-sheet-item' + (it.danger ? ' is-danger' : '') + '" data-item="' + i + '">'
				+ icon(it.icon || 'file') + '<span>' + esc(it.label) + '</span></button>';
		}).join('') + '</div>';
	var o = this.overlay(html, { sheet: true });
	o.wrap.querySelector('[data-close]').addEventListener('click', o.close);
	o.wrap.querySelectorAll('[data-item]').forEach(function(b) {
		b.addEventListener('click', function() {
			var it = items[+b.getAttribute('data-item')];
			o.close();
			if (it && it.run) window.setTimeout(it.run, 60);
		});
	});
};

FileAssistantApp.prototype.dialog = function(title, bodyHtml, actions, onClose) {
	var html = '<div class="fm-dialog-head"><span class="fm-dialog-title">' + esc(title) + '</span>'
		+ '<button type="button" class="fm-iconbtn" data-close="1" aria-label="' + _('Close') + '">' + icon('x') + '</button></div>'
		+ '<div class="fm-dialog-content">' + bodyHtml + '</div>'
		+ '<div class="fm-dialog-actions">' + (actions || []).map(function(a, i) {
			return '<button type="button" class="fm-btn ' + (a.danger ? 'fm-btn-danger' : (a.primary ? 'fm-btn-primary' : 'fm-btn-ghost')) + '" data-action="' + i + '">' + esc(a.label) + '</button>';
		}).join('') + '</div>';
	var o = this.overlay(html, { onClose: onClose });
	o.wrap.querySelector('[data-close]').addEventListener('click', o.close);
	o.wrap.querySelectorAll('[data-action]').forEach(function(b) {
		b.addEventListener('click', function() {
			var a = actions[+b.getAttribute('data-action')];
			if (a && a.run) a.run(o);
		});
	});
	if (o.dialog.querySelector('input, textarea, select')) o.dialog.querySelector('input, textarea, select').focus();
	return o;
};

FileAssistantApp.prototype.confirm = function(opt) {
	var self = this;
	return new Promise(function(resolve) {
		var settled = false;
		var finish = function(v) {
			if (settled) return;
			settled = true;
			resolve(v);
		};
		self.dialog(opt.title, '<p class="fm-dialog-text">' + esc(opt.message) + '</p>', [
			{ label: opt.cancel || _('Cancel'), run: function(d) { finish(false); d.close(); } },
			{ label: opt.ok || _('OK'), primary: !opt.danger, danger: !!opt.danger, run: function(d) { finish(true); d.close(); } }
		], function() { finish(false); });
	});
};

FileAssistantApp.prototype.prompt = function(opt) {
	var self = this;
	return new Promise(function(resolve) {
		var settled = false;
		var finish = function(v) { if (!settled) { settled = true; resolve(v); } };
		var body = '<label class="fm-label">' + esc(opt.label || '') + '</label>'
			+ '<input type="text" class="fm-input" value="' + esc(opt.value || '') + '" placeholder="' + esc(opt.placeholder || '') + '">';
		var o = self.dialog(opt.title, body, [
			{ label: _('Cancel'), run: function(d) { finish(null); d.close(); } },
			{ label: opt.ok || _('OK'), primary: true, run: function(d) {
				var v = d.dialog.querySelector('.fm-input').value.trim();
				finish(v || null);
				d.close();
			} }
		], function() { finish(null); });
		var inp = o.dialog.querySelector('.fm-input');
		inp.addEventListener('keydown', function(ev) {
			if (ev.key === 'Enter') {
				ev.preventDefault();
				var v = inp.value.trim();
				finish(v || null);
				o.close();
			}
		});
	});
};

FileAssistantApp.prototype.toast = function(msg, type) {
	var el = document.createElement('div');
	el.className = 'fm-toast' + (type === 'error' ? ' is-error' : '') + (type === 'success' ? ' is-success' : '');
	el.innerHTML = (type === 'error' ? icon('alert') : icon('check')) + '<span>' + esc(msg) + '</span>';
	this.UI.toasts.appendChild(el);
	window.setTimeout(function() {
		el.classList.add('is-out');
		window.setTimeout(function() {
			if (el.parentNode) el.parentNode.removeChild(el);
		}, 220);
	}, 3800);
};

/* --------------------------------------------------------------------- */
/* info / permissions / editor / preview                                 */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.showInfo = function(e) {
	var self = this;
	this.apiGet('info', { path: e.path }).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		var rows = [
			[_('Name'), j.link ? j.name + ' → ' + (j.target || '?') : j.name],
			[_('Path'), j.path],
			[_('Type'), j.type === 'dir' ? _('Folder') : _('File')],
			[_('Size'), j.type === 'dir' ? _('Folder') : j.size],
			[_('Modified'), j.mtime],
			[_('Permissions'), j.mode],
			[_('Owner'), j.uid + ':' + j.gid]
		];
		var body = '<dl class="fm-dl">' + rows.map(function(r) {
			return '<dt>' + esc(r[0]) + '</dt><dd>' + esc(String(r[1])) + '</dd>';
		}).join('') + '</dl>';
		self.dialog(_('Info'), body, [
			{ label: _('Permissions'), run: function(d) { d.close(); self.permissions(e); } },
			{ label: _('Close'), primary: true, run: function(d) { d.close(); } }
		]);
	});
};

FileAssistantApp.prototype.permissions = function(e) {
	var self = this;
	this.apiGet('info', { path: e.path }).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		self.prompt({
			title: _('Permissions'),
			label: _('Octal mode, for example 755'),
			value: j.mode,
			ok: _('Apply')
		}).then(function(mode) {
			if (!mode) return;
			return self.apiForm('chmod', { path: e.path, mode: mode }).then(function(r) {
				if (r.error) { self.toast(errText(r), 'error'); return; }
				self.toast(_('Permissions updated.'));
				self.loadDir(self.S.path, { silent: true });
			});
		});
	});
};

FileAssistantApp.prototype.editFile = function(e) {
	var self = this;
	this.apiGet('readfile', { path: e.path }).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		var body = '<div class="fm-editor">'
			+ '<textarea class="fm-textarea" spellcheck="false" aria-label="' + _('File content') + '"></textarea>'
			+ '<div class="fm-editor-foot"><span class="fm-muted">' + esc(e.path) + '</span>'
			+ '<span class="fm-muted" data-role="count"></span></div></div>';
		var o = self.dialog(_('Edit') + ' · ' + e.name, body, [
			{ label: _('Cancel'), run: function(d) { d.close(); } },
			{ label: _('Save'), primary: true, run: function(d) {
				var ta = d.dialog.querySelector('.fm-textarea');
				var text = ta.value;
				if (text.length > 96 * 1024) { self.toast(_('The file is too large to edit here.'), 'error'); return; }
				self.apiPostRaw('writefile', { path: e.path }, new Blob([text], { type: 'application/octet-stream' })).then(function(r) {
					if (r.error) { self.toast(errText(r), 'error'); return; }
					d.close();
					self.toast(_('Saved.'));
					self.loadDir(self.S.path, { silent: true });
				});
			} }
		]);
		var ta = o.dialog.querySelector('.fm-textarea');
		ta.value = j.content || '';
		var count = o.dialog.querySelector('[data-role="count"]');
		function upd() { count.textContent = fmtBytes(new Blob([ta.value]).size); }
		ta.addEventListener('input', upd);
		upd();
		ta.focus();
	});
};

FileAssistantApp.prototype.preview = function(e) {
	var self = this;
	var name = e.name;
	var url = this.apiUrl('raw', { path: e.path });
	var ext = (name.match(/\.([^./]+)$/) || [])[1].toLowerCase();
	var images = /^(png|jpe?g|gif|webp|svg|bmp|ico|avif)$/;
	var videos = /^(mp4|webm|mov|mkv|m4v|ts)$/;
	var audio = /^(mp3|wav|flac|aac|ogg|m4a|opus)$/;
	var text = /^(txt|log|md|conf|cfg|ini|sh|py|lua|js|json|html|htm|css|xml|yaml|yml|uci)$/;

	var head = '<div class="fm-preview-head"><span class="fm-preview-name">' + esc(name) + '</span>'
		+ '<span class="fm-preview-actions">'
		+ '<a class="fm-iconbtn" href="' + esc(this.apiUrl('download', { path: e.path })) + '" title="' + _('Download') + '">' + icon('download') + '</a>'
		+ '<button type="button" class="fm-iconbtn" data-close="1" aria-label="' + _('Close') + '">' + icon('x') + '</button>'
		+ '</span></div>';
	var body = '';
	if (images.test(ext || ''))
		body = '<div class="fm-preview-media"><img alt="' + esc(name) + '" src="' + esc(url) + '"></div>';
	else if (videos.test(ext || ''))
		body = '<div class="fm-preview-media"><video controls playsinline preload="metadata" src="' + esc(url) + '"></video></div>';
	else if (audio.test(ext || ''))
		body = '<div class="fm-preview-media fm-preview-audio">' + icon('audio') + '<audio controls preload="metadata" src="' + esc(url) + '"></audio></div>';
	else if (ext === 'pdf')
		body = '<div class="fm-preview-fallback">' + icon('pdf') + '<strong>' + _('PDF document') + '</strong>'
			+ '<span>' + _('Open it in a new tab, or download it here.') + '</span>'
			+ '<a class="fm-btn fm-btn-primary" target="_blank" rel="noopener" href="' + esc(url) + '">' + icon('external') + '<span>' + _('Open') + '</span></a></div>';
	else if (text.test(ext || ''))
		body = '<pre class="fm-preview-text" data-role="text">' + _('Loading…') + '</pre>';
	else
		body = '<div class="fm-preview-fallback">' + icon('file') + '<strong>' + _('No preview available') + '</strong>'
			+ '<span>' + _('This file type cannot be shown in the browser.') + '</span>'
			+ '<button type="button" class="fm-btn fm-btn-primary" data-act="dl">' + icon('download') + '<span>' + _('Download') + '</span></button></div>';

	var html = '<div class="fm-preview">' + head + '<div class="fm-preview-body">' + body + '</div></div>';
	var o = this.overlay(html, { sheet: false });
	o.wrap.classList.add('fm-overlay-preview');
	o.wrap.querySelector('[data-close]').addEventListener('click', o.close);
	var dl = o.wrap.querySelector('[data-act="dl"]');
	if (dl) dl.addEventListener('click', function() { self.downloadEntry(e); });
	if (text.test(ext || '')) {
		this.apiGet('readfile', { path: e.path }).then(function(j) {
			var el = o.wrap.querySelector('[data-role="text"]');
			if (!el) return;
			el.textContent = j.error ? errText(j) : j.content;
		});
	}
};

/* --------------------------------------------------------------------- */
/* folder picker                                                         */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.pickFolder = function(title, start) {
	var self = this;
	return new Promise(function(resolve) {
		var settled = false;
		var cur = start || self.S.path;
		var finish = function(v) { if (!settled) { settled = true; resolve(v); } };
		var o = self.overlay('<div class="fm-dialog-head"><span class="fm-dialog-title">' + esc(title) + '</span>'
			+ '<button type="button" class="fm-iconbtn" data-close="1" aria-label="' + _('Close') + '">' + icon('x') + '</button></div>'
			+ '<div class="fm-picker"><div class="fm-picker-crumbs" data-role="pcrumbs"></div>'
			+ '<ul class="fm-picker-list" data-role="plist"></ul></div>'
			+ '<div class="fm-dialog-actions"><button type="button" class="fm-btn fm-btn-ghost" data-cancel="1">' + _('Cancel') + '</button>'
			+ '<button type="button" class="fm-btn fm-btn-primary" data-use="1">' + _('Use this folder') + '</button></div>',
			{ onClose: function() { finish(null); } });
		var list = o.wrap.querySelector('[data-role="plist"]');
		var crumbs = o.wrap.querySelector('[data-role="pcrumbs"]');

		function load(p) {
			self.apiGet('list', { path: p }).then(function(j) {
				if (j.error) { self.toast(errText(j), 'error'); return; }
				cur = j.path;
				var parts = cur === '/' ? [] : cur.split('/').filter(Boolean);
				var acc = '';
				crumbs.innerHTML = '<button type="button" class="fm-crumb" data-p="/">' + icon('home') + '</button>'
					+ parts.map(function(seg) {
						acc += '/' + seg;
						return icon('chevronRight', 'fm-crumb-sep') + '<button type="button" class="fm-crumb" data-p="' + esc(acc) + '">' + esc(seg) + '</button>';
					}).join('');
				crumbs.querySelectorAll('[data-p]').forEach(function(b) {
					b.addEventListener('click', function() { load(b.getAttribute('data-p')); });
				});
				var dirs = (j.entries || []).filter(function(e) { return e.type === 'dir' && e.name.charAt(0) !== '.'; });
				list.innerHTML = dirs.length ? dirs.map(function(d) {
					return '<li><button type="button" class="fm-picker-item" data-d="' + esc(d.name) + '">' + icon('folder') + '<span>' + esc(d.name) + '</span>' + icon('chevronRight') + '</button></li>';
				}).join('') : '<li class="fm-picker-empty">' + _('No subfolders') + '</li>';
				list.querySelectorAll('[data-d]').forEach(function(b) {
					b.addEventListener('click', function() { load(joinPath(cur, b.getAttribute('data-d'))); });
				});
			});
		}
		o.wrap.querySelector('[data-close]').addEventListener('click', o.close);
		o.wrap.querySelector('[data-cancel]').addEventListener('click', o.close);
		o.wrap.querySelector('[data-use]').addEventListener('click', function() {
			o.close();
			finish(cur);
		});
		load(cur);
	});
};

/* --------------------------------------------------------------------- */
/* uploads                                                               */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.enqueueFiles = function(files, kind) {
	var self = this;
	if (!files || !files.length) return;
	Array.prototype.slice.call(files).forEach(function(file) {
		self.S.uploadChain = self.S.uploadChain.then(function() {
			return self.uploadFile(file, kind);
		}).catch(function(err) {
			self.toast(errText(err), 'error');
		});
	});
};

FileAssistantApp.prototype.ensureCgi = function() {
	var S = this.S;
	if (S.cgiOk !== null) return Promise.resolve(S.cgiOk);
	if (S.cgiProbe) return S.cgiProbe;
	S.cgiProbe = fetch('/cgi-bin/fileassistant-upload?id=probe&token=probe', {
		method: 'POST',
		credentials: 'same-origin',
		body: ''
	}).then(function(r) {
		return r.text().then(function(t) {
			try { JSON.parse(t); return true; }
			catch (e) { return false; }
		});
	}).catch(function() { return false; }).then(function(v) {
		S.cgiOk = v;
		S.cgiProbe = null;
		return v;
	});
	return S.cgiProbe;
};

FileAssistantApp.prototype.xhrChunk = function(id, token, offset, blob, onProgress) {
	return new Promise(function(resolve, reject) {
		var xhr = new XMLHttpRequest();
		xhr.open('POST', '/cgi-bin/fileassistant-upload?id=' + encodeURIComponent(id) + '&token=' + encodeURIComponent(token) + '&offset=' + offset, true);
		xhr.setRequestHeader('Content-Type', 'application/octet-stream');
		xhr.upload.onprogress = function(ev) {
			if (ev.lengthComputable && onProgress) onProgress(ev.loaded);
		};
		xhr.onerror = function() { reject({ code: 'ERR_NETWORK', error: 'ERR_NETWORK' }); };
		xhr.onload = function() {
			var j;
			try { j = JSON.parse(xhr.responseText); }
			catch (e) { reject({ code: 'ERR_NETWORK', error: 'ERR_NETWORK' }); return; }
			if (xhr.status >= 200 && xhr.status < 300 && j.ok) resolve(j);
			else if (j.size != null && (xhr.status === 409 || j.error === 'Offset mismatch')) resolve({ resync: j.size });
			else reject(j);
		};
		xhr.send(blob);
	});
};

FileAssistantApp.prototype.uploadFile = function(file, kind) {
	var self = this;
	var task = {
		file: file,
		name: file.name,
		size: file.size,
		kind: kind,
		sent: 0,
		state: 'starting',
		id: null,
		token: null,
		mode: null,
		chunkSize: 0,
		cancelled: false
	};
	this.S.transfers.push(task);
	this.renderActivity();
	var startApi = (kind === 'install') ? 'install_start' : 'upload_start';
	var startFields = (kind === 'install')
		? { name: file.name, size: file.size }
		: { path: this.S.path, name: file.name, size: file.size };

	return this.apiForm(startApi, startFields).then(function(j) {
		if (j.error) {
			task.state = 'error';
			task.message = errText(j);
			self.renderActivity();
			throw j;
		}
		task.id = j.id;
		task.token = j.token;
		return self.ensureCgi().then(function(cgi) {
			task.mode = cgi ? 'cgi' : 'http';
			task.chunkSize = cgi ? (j.cgi_chunk || 4194304) : (j.lua_chunk || 57344);
			task.state = 'uploading';
			self.renderActivity();
			return self.pumpChunks(task);
		});
	}).then(function() {
		if (task.cancelled) return;
		if (kind === 'install') {
			return self.installRunQueued(task).then(function(j) {
				if (j.error) { task.state = 'error'; task.message = errText(j); self.renderActivity(); throw j; }
				task.state = 'done';
				self.renderActivity();
				self.S.installOffset = 0;
				self.UI.log.textContent = '';
				self.startInstallPoll();
				self.toast(_('Installer started.'));
			});
		}
		return self.apiForm('upload_finish', { id: task.id }).then(function(j) {
			if (j.error) { task.state = 'error'; task.message = errText(j); self.renderActivity(); throw j; }
			task.state = 'done';
			task.sent = task.size;
			self.renderActivity();
			self.toast(_('Uploaded') + ': ' + j.name);
			self.loadDir(self.S.path, { silent: true });
		});
	}).catch(function(err) {
		if (task.state === 'cancelled') return;
		if (task.state !== 'error') {
			task.state = 'error';
			task.message = errText(err);
			self.renderActivity();
		}
	});
};

FileAssistantApp.prototype.pumpChunks = function(task) {
	var self = this;
	var offset = 0;
	var stalls = 0;

	function send(blob) {
		if (task.mode === 'cgi')
			return self.xhrChunk(task.id, task.token, offset, blob, function(loaded) {
				task.sent = Math.min(task.size, offset + loaded);
				self.renderActivity();
			});
		return self.apiPostRaw('upload_chunk', { id: task.id, offset: offset }, blob).then(function(j) {
			if (j.error && j.code !== 'ERR_OFFSET') throw j;
			return j;
		});
	}

	function next() {
		if (task.cancelled) return Promise.reject({ code: 'ERR_CANCELLED', error: 'ERR_CANCELLED' });
		if (offset >= task.size) return Promise.resolve();
		var end = Math.min(offset + task.chunkSize, task.size);
		var blob = task.file.slice(offset, end);
		var attempts = 0;
		function attempt() {
			return send(blob).then(function(j) {
				var size = (j.resync != null) ? j.resync : j.size;
				if (size == null) size = offset + (end - offset);
				if (size <= offset) stalls++;
				else stalls = 0;
				offset = size;
				task.sent = Math.max(task.sent, offset);
				self.renderActivity();
				if (stalls >= 3)
					throw { code: 'ERR_NETWORK', error: 'ERR_NETWORK' };
				return next();
			}).catch(function(err) {
				if (err && err.code === 'ERR_CANCELLED') throw err;
				if (++attempts >= 3) throw err;
				return new Promise(function(r) { window.setTimeout(r, 350 * attempts); }).then(attempt);
			});
		}
		return attempt();
	}
	return next();
};

/*
 * The backend runs one installer at a time and reports ERR_BUSY while the
 * previous one is alive. A batch of dropped packages is uploaded and
 * submitted back to back, so every file after the first would hit that
 * check. Queue instead of failing: keep the uploaded session and retry
 * until the running installer has finished.
 */
FileAssistantApp.prototype.installRunQueued = function(task) {
	var self = this;
	if (task.cancelled)
		return Promise.reject({ code: 'ERR_CANCELLED', error: 'ERR_CANCELLED' });
	return this.apiForm('install_run', { id: task.id }).then(function(j) {
		if (j && (j.code === 'ERR_BUSY' || j.error === 'ERR_BUSY')) {
			if (task.state !== 'queued') {
				task.state = 'queued';
				self.renderActivity();
			}
			return new Promise(function(resolve) { window.setTimeout(resolve, 1500); })
				.then(function() { return self.installRunQueued(task); });
		}
		return j;
	});
};

FileAssistantApp.prototype.cancelTransfer = function(task) {
	task.cancelled = true;
	var self = this;
	if (task.id)
		this.apiForm('upload_cancel', { id: task.id }).catch(function() {});
	task.state = 'cancelled';
	this.renderActivity();
};

FileAssistantApp.prototype.renderActivity = function() {
	var self = this;
	var items = [];
	this.S.transfers.forEach(function(t) {
		var pct = t.size ? Math.min(100, Math.round(t.sent * 100 / t.size)) : (t.state === 'done' ? 100 : 0);
		var status;
		if (t.state === 'done') status = _('Uploaded');
		else if (t.state === 'error') status = t.message || _('Failed');
		else if (t.state === 'cancelled') status = _('Cancelled');
		else if (t.state === 'queued') status = _('Waiting for the running installer…');
		else status = fmtBytes(t.sent) + ' / ' + fmtBytes(t.size);
		items.push({ html: '<div class="fm-activity-item">'
			+ '<span class="fm-tile fm-tile-upload">' + icon(t.kind === 'install' ? 'package' : 'upload') + '</span>'
			+ '<span class="fm-activity-main"><span class="fm-activity-name">' + esc(t.name) + '</span>'
			+ '<span class="fm-bar"><span class="fm-bar-fill' + (t.state === 'error' ? ' is-error' : '') + '" style="width:' + pct + '%"></span></span>'
			+ '<span class="fm-activity-status">' + esc(status) + '</span></span>'
			+ ((t.state === 'uploading' || t.state === 'starting' || t.state === 'queued') ? '<button type="button" class="fm-iconbtn" data-cancel-transfer="' + self.S.transfers.indexOf(t) + '" aria-label="' + _('Cancel') + '">' + icon('x') + '</button>' : '')
			+ '</div>' });
	});
	this.S.ztasks.forEach(function(t) {
		var pct = t.total > 0 ? Math.min(100, Math.round(t.done * 100 / t.total)) : 0;
		var label = t.state === 'running' ? (t.total > 0 ? t.done + ' / ' + t.total : _('Working…')) : t.state;
		items.push({ html: '<div class="fm-activity-item">'
			+ '<span class="fm-tile fm-tile-archive">' + icon('archive') + '</span>'
			+ '<span class="fm-activity-main"><span class="fm-activity-name">' + esc(t.label) + '</span>'
			+ '<span class="fm-bar"><span class="fm-bar-fill' + (t.state === 'error' ? ' is-error' : '') + '" style="width:' + pct + '%"></span></span>'
			+ '<span class="fm-activity-status">' + esc(label) + '</span></span>'
			+ (t.state === 'running' ? '<button type="button" class="fm-iconbtn" data-cancel-task="' + self.S.ztasks.indexOf(t) + '" aria-label="' + _('Cancel') + '">' + icon('x') + '</button>' : '')
			+ '</div>' });
	});
	var html = '<div class="fm-activity-head"><span>' + _('Activity') + '</span>'
		+ '<button type="button" class="fm-iconbtn" data-activity-clear="1" aria-label="' + _('Close') + '">' + icon('x') + '</button></div>'
		+ items.map(function(i) { return i.html; }).join('');
	this.UI.activity.innerHTML = html;
	this.UI.activity.hidden = items.length === 0;
	this.UI.activity.querySelector('[data-activity-clear]').addEventListener('click', function() {
		self.S.transfers = self.S.transfers.filter(function(t) { return t.state === 'uploading' || t.state === 'starting'; });
		self.S.ztasks = self.S.ztasks.filter(function(t) { return t.state === 'running'; });
		self.renderActivity();
	});
	this.UI.activity.querySelectorAll('[data-cancel-transfer]').forEach(function(b) {
		b.addEventListener('click', function() { self.cancelTransfer(self.S.transfers[+b.getAttribute('data-cancel-transfer')]); });
	});
	this.UI.activity.querySelectorAll('[data-cancel-task]').forEach(function(b) {
		b.addEventListener('click', function() {
			var t = self.S.ztasks[+b.getAttribute('data-cancel-task')];
			if (!t) return;
			self.apiForm('ztask_cancel', { task: t.id }).then(function() {
				t.state = 'cancelled';
				self.renderActivity();
			});
		});
	});
};

/* --------------------------------------------------------------------- */
/* installer                                                             */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.chooseInstaller = function() {
	var self = this;
	var exts = this.acceptedExts || ['sh', 'run'];
	var input = document.createElement('input');
	input.type = 'file';
	input.accept = exts.map(function(e) { return '.' + e; }).join(',');
	input.addEventListener('change', function() {
		if (input.files && input.files[0])
			self.enqueueFiles([input.files[0]], 'install');
	});
	input.click();
};

FileAssistantApp.prototype.fetchInstaller = function() {
	var url = (this.UI.fetchurl.value || '').trim();
	var args = (this.UI.fetchargs.value || '').trim();
	var self = this;
	if (!url) { this.UI.fetchurl.focus(); return; }
	var name = (url.split(/[?#]/)[0].split('/').pop() || '');
	var ext = (name.match(/\.([^./]+)$/) || [])[1] || '';
	ext = ext.toLowerCase();
	var accepted = this.acceptedExts || ['sh', 'run'];
	if (accepted.indexOf(ext) < 0) {
		this.toast(_('This file type is not supported.') + ' (' + (ext ? '.' + ext : name) + ')', 'error');
		return;
	}
	this.apiForm('install_fetch', { url: url, args: args }).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		self.UI.log.textContent = '';
		self.S.installOffset = 0;
		self.UI.fetchurl.value = '';
		self.startInstallPoll();
		self.toast(_('Installer started.'));
	});
};

FileAssistantApp.prototype.setInstallChip = function(state) {
	var el = this.UI.logstate;
	var map = {
		running: _('Installing…'),
		done: _('Finished'),
		error: _('Failed'),
		cancelled: _('Cancelled'),
		stopped: _('Stopped'),
		idle: ''
	};
	if (!state || state === 'idle') { el.hidden = true; return; }
	el.hidden = false;
	el.textContent = map[state] || state;
	el.className = 'fm-logstate is-' + state;
	var cancelBtn = this.root.querySelector('[data-act="install-cancel"]');
	var cleanBtn = this.root.querySelector('[data-act="install-clean"]');
	cancelBtn.hidden = state !== 'running';
	cleanBtn.hidden = state === 'running' || state === 'idle';
};

FileAssistantApp.prototype.syncInstall = function() {
	var self = this;
	this.apiGet('install_status').then(function(st) {
		self.S.installState = st;
		if (st.state && st.state !== 'idle') self.setInstallChip(st.state);
		else self.setInstallChip('idle');
		if (st.state === 'running') {
			self.startInstallPoll();
		}
		else if (st.state && st.state !== 'idle') {
			self.pullLog();
		}
	});
};

FileAssistantApp.prototype.startInstallPoll = function() {
	var self = this;
	if (this.S.installTimer) return;
	this.setInstallChip('running');
	this.pullLog();
	this.S.installTimer = window.setInterval(function() {
		self.pullLog();
	}, 1200);
};

FileAssistantApp.prototype.stopInstallPoll = function() {
	if (this.S.installTimer) {
		window.clearInterval(this.S.installTimer);
		this.S.installTimer = null;
	}
};

FileAssistantApp.prototype.pullLog = function() {
	var self = this;
	var S = this.S;
	return this.apiGet('install_log', { offset: S.installOffset }).then(function(j) {
		if (j.error && j.code !== 'ERR_TOKEN') return;
		if (j.data) {
			var pre = self.UI.log;
			var atBottom = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 30;
			pre.appendChild(document.createTextNode(j.data));
			S.installOffset = j.offset;
			if (atBottom) pre.scrollTop = pre.scrollHeight;
			if (j.data.length >= 65536)
				return self.pullLog();
		}
		else if (j.offset != null)
			S.installOffset = j.offset;
		if (j.cancelled) { self.setInstallChip('cancelled'); self.stopInstallPoll(); }
		else if (j.rc != null) { self.setInstallChip(j.rc === 0 ? 'done' : 'error'); self.stopInstallPoll(); }
		else if (!j.running) {
			/* Process ended but rc not written yet; confirm via status. */
			self.apiGet('install_status').then(function(st) {
				if (st.state && st.state !== 'running') { self.setInstallChip(st.state); self.stopInstallPoll(); self.pullLog(); }
			});
		}
	});
};

FileAssistantApp.prototype.cancelInstall = function() {
	var self = this;
	this.apiForm('install_cancel', {}).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		self.setInstallChip('cancelled');
		self.stopInstallPoll();
		self.toast(_('Installer stopped.'));
	});
};

FileAssistantApp.prototype.cleanInstall = function() {
	var self = this;
	this.apiForm('install_clean', {}).then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		self.UI.log.textContent = '';
		self.S.installOffset = 0;
		self.setInstallChip('idle');
	});
};

/* --------------------------------------------------------------------- */
/* storage / settings / about                                            */
/* --------------------------------------------------------------------- */

FileAssistantApp.prototype.showTrash = function() {
	var self = this;
	this.apiGet('trash_list').then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		var entries = j.entries || [];
		var body = entries.length
			? '<div class="fm-trashlist">' + entries.map(function(e) {
				var iconName = e.icon || 'file';
				return '<div class="fm-trashrow">'
					+ '<span class="fm-tile fm-tile-' + esc(iconName) + '">' + icon(iconName) + '</span>'
					+ '<span class="fm-cell"><span class="fm-name">' + esc(e.name) + '</span>'
					+ '<span class="fm-meta">' + esc(e.original) + (e.size_fmt ? ' · ' + esc(e.size_fmt) : '') + '</span></span>'
					+ '<button type="button" class="fm-iconbtn" data-restore="' + esc(e.path) + '" title="' + _('Restore') + '" aria-label="' + _('Restore') + '">' + icon('undo') + '</button>'
					+ '<button type="button" class="fm-iconbtn fm-iconbtn-danger" data-purge="' + esc(e.path) + '" title="' + _('Delete') + '" aria-label="' + _('Delete') + '">' + icon('trash') + '</button>'
					+ '</div>';
			}).join('') + '</div>'
			: '<div class="fm-empty fm-empty-inline"><span class="fm-empty-ico">' + icon('trash') + '</span>'
				+ '<strong>' + _('The recycle bin is empty.') + '</strong>'
				+ '<span>' + _('Deleted items appear here before they are removed for good.') + '</span></div>';
		var o = self.dialog(_('Recycle bin'), body, [
			{ label: _('Empty recycle bin'), danger: true, run: function(d) {
				if (!entries.length) { d.close(); return; }
				self.confirm({
					title: _('Empty recycle bin'),
					message: _('Empty the recycle bin? This cannot be undone.'),
					ok: _('Empty recycle bin'),
					danger: true
				}).then(function(yes) {
					if (!yes) return;
					self.apiForm('trash_empty', {}).then(function(r) {
						if (r.error) { self.toast(errText(r), 'error'); return; }
						d.close();
						self.toast(_('Recycle bin emptied.'));
					});
				});
			} },
			{ label: _('Close'), primary: true, run: function(d) { d.close(); } }
		]);
		o.wrap.querySelectorAll('[data-restore]').forEach(function(b) {
			b.addEventListener('click', function() {
				self.apiForm('trash_restore', { path: b.getAttribute('data-restore') }).then(function(r) {
					if (r.error) { self.toast(errText(r), 'error'); return; }
					o.close();
					self.toast(_('Restored.'));
					self.loadDir(self.S.path, { silent: true });
				});
			});
		});
		o.wrap.querySelectorAll('[data-purge]').forEach(function(b) {
			b.addEventListener('click', function() {
				self.confirm({
					title: _('Delete'),
					message: _('Delete this item permanently?'),
					ok: _('Delete'),
					danger: true
				}).then(function(yes) {
					if (!yes) return;
					self.apiForm('trash_delete', { path: b.getAttribute('data-purge') }).then(function(r) {
						if (r.error) { self.toast(errText(r), 'error'); return; }
						o.close();
						self.toast(_('Deleted permanently.'));
					});
				});
			});
		});
	});
};

FileAssistantApp.prototype.showStorage = function() {
	var self = this;
	Promise.all([this.apiGet('disk_status'), this.apiGet('stat', { path: this.S.path })]).then(function(res) {
		var ds = res[0] || {};
		var stat = res[1] || {};
		var body = '<div class="fm-storage-block">'
			+ '<div class="fm-storage-title">' + _('Current folder') + '</div>'
			+ '<div class="fm-ruler"><span class="fm-ruler-used" style="width:' + Math.max(0, Math.min(100, +stat.percent || 0)) + '%"></span></div>'
			+ '<div class="fm-ruler-meta"><span>' + esc(stat.used_fmt || '') + ' ' + _('used') + '</span><span>' + esc(stat.available_fmt || '') + ' ' + _('free') + '</span></div>'
			+ '</div>';
		var disks = ds.disks || [];
		if (disks.length) {
			body += '<div class="fm-storage-title">' + _('Disks') + '</div><div class="fm-disklist">';
			disks.forEach(function(d) {
				var st = d.state === 'standby' ? _('Sleeping') : (d.state === 'idle' ? _('Active') : _('Unknown'));
				body += '<button type="button" class="fm-diskrow" data-disk="' + esc(d.name) + '">'
					+ '<span class="fm-tile fm-tile-disk">' + icon('disk') + '</span>'
					+ '<span class="fm-cell"><span class="fm-name">/dev/' + esc(d.name) + '</span>'
					+ '<span class="fm-meta">' + (d.type === 'usb' ? _('USB drive') : _('Hard disk')) + ' · ' + st + '</span></span>'
					+ icon('chevronRight') + '</button>';
			});
			body += '</div>';
		}
		else {
			body += '<div class="fm-storage-title">' + _('Disks') + '</div><p class="fm-muted">' + _('No hard disks or USB drives detected.') + '</p>';
		}
		if (ds.emmc) {
			var em = ds.emmc;
			body += '<div class="fm-storage-title">' + _('eMMC health') + '</div>'
				+ '<div class="fm-emmc"><div class="fm-emmc-row"><span>' + _('Estimated life') + ' A</span><strong>' + em.life_a + '%</strong></div>'
				+ '<div class="fm-bar"><span class="fm-bar-fill' + (em.life_a < 20 ? ' is-error' : '') + '" style="width:' + em.life_a + '%"></span></div>'
				+ '<div class="fm-emmc-row"><span>' + _('Estimated life') + ' B</span><strong>' + em.life_b + '%</strong></div>'
				+ '<div class="fm-bar"><span class="fm-bar-fill' + (em.life_b < 20 ? ' is-error' : '') + '" style="width:' + em.life_b + '%"></span></div></div>';
		}
		var o = self.dialog(_('Storage'), body, [{ label: _('Close'), primary: true, run: function(d) { d.close(); } }]);
		o.wrap.querySelectorAll('[data-disk]').forEach(function(b) {
			b.addEventListener('click', function() { self.showDiskInfo(b.getAttribute('data-disk')); });
		});
	});
};

FileAssistantApp.prototype.showDiskInfo = function(disk) {
	var self = this;
	this.apiGet('disk_info', { disk: disk }).then(function(j) {
		if (j.error || j.ok === false) { self.toast(errText(j), 'error'); return; }
		var rows = [
			[_('Status'), j.state === 'standby' ? _('Sleeping') : (j.state === 'idle' ? _('Active') : _('Unknown'))],
			[_('Model'), j.model || '—'],
			[_('Serial'), j.serial || '—'],
			[_('Firmware'), j.firmware || '—'],
			[_('Capacity'), j.capacity_fmt || '—'],
			[_('File system usage'), (j.used_fmt || '—') + ' / ' + (j.total_fmt || '—')],
			[_('Power-on hours'), j.hours ? String(j.hours) : '—'],
			[_('Power cycles'), j.cycles ? String(j.cycles) : '—'],
			[_('Temperature'), j.temp ? j.temp + ' °C' : '—'],
			[_('SMART health'), j.health || '—'],
			[_('I/O errors'), String(j.ioerr || 0)]
		];
		var body = '<dl class="fm-dl">' + rows.map(function(r) {
			return '<dt>' + esc(r[0]) + '</dt><dd>' + esc(r[1]) + '</dd>';
		}).join('') + '</dl>';
		self.dialog('/dev/' + disk, body, [{ label: _('Close'), primary: true, run: function(d) { d.close(); } }]);
	});
};

FileAssistantApp.prototype.showSettings = function() {
	var self = this;
	var S = this.S;
	var body = '<div class="fm-form">'
		+ '<label class="fm-label" for="fm-home">' + _('Start folder') + '</label>'
		+ '<div class="fm-inputrow"><input id="fm-home" class="fm-input" type="text" value="' + esc(S.home) + '">'
		+ '<button type="button" class="fm-btn fm-btn-ghost" data-use-path="1">' + _('Current folder') + '</button></div>'
		+ '<label class="fm-toggle"><input type="checkbox" data-set="showHidden"' + (S.showHidden ? ' checked' : '') + '>'
		+ '<span>' + _('Show hidden files') + '</span></label>'
		+ '<label class="fm-toggle"><input type="checkbox" data-set="jump"' + (S.jump ? ' checked' : '') + '>'
		+ '<span>' + _('Open files on a single tap') + '</span></label>'
		+ '<label class="fm-label">' + _('Default view') + '</label>'
		+ '<div class="fm-segmented" role="group">'
		+ '<button type="button" class="fm-seg' + (S.view === 'list' ? ' is-on' : '') + '" data-view="list">' + icon('list') + '<span>' + _('List') + '</span></button>'
		+ '<button type="button" class="fm-seg' + (S.view === 'grid' ? ' is-on' : '') + '" data-view="grid">' + icon('grid') + '<span>' + _('Grid') + '</span></button>'
		+ '</div></div>';
	var o = this.dialog(_('Settings'), body, [
		{ label: _('Cancel'), run: function(d) { d.close(); } },
		{ label: _('Save'), primary: true, run: function(d) {
			var home = d.dialog.querySelector('#fm-home').value.trim();
			var showHidden = d.dialog.querySelector('[data-set="showHidden"]').checked;
			var jump = d.dialog.querySelector('[data-set="jump"]').checked;
			var view = d.dialog.querySelector('[data-view].is-on');
			view = view ? view.getAttribute('data-view') : S.view;
			self.apiPost('settings', null, JSON.stringify({
				home: home, showHidden: showHidden, jump: jump, view: view,
				sortBy: S.sortBy, sortDesc: S.sortDesc
			}), 'application/json').then(function(j) {
				if (j.error) { self.toast(errText(j), 'error'); return; }
				d.close();
				self.S.home = j.settings.home;
				self.S.showHidden = !!j.settings.showHidden;
				self.S.jump = !!j.settings.jump;
				self.S.view = j.settings.view;
				self.updateViewButton();
				self.renderList();
				self.toast(_('Settings saved.'));
			});
		} }
	]);
	o.wrap.querySelector('[data-use-path]').addEventListener('click', function() {
		o.dialog.querySelector('#fm-home').value = self.S.path;
	});
	o.wrap.querySelectorAll('[data-view]').forEach(function(b) {
		b.addEventListener('click', function() {
			o.dialog.querySelectorAll('[data-view]').forEach(function(x) { x.classList.remove('is-on'); });
			b.classList.add('is-on');
		});
	});
};

FileAssistantApp.prototype.saveSettings = function(patch) {
	var S = this.S;
	var fields = {
		home: S.home, showHidden: S.showHidden, jump: S.jump,
		view: S.view, sortBy: S.sortBy, sortDesc: S.sortDesc
	};
	Object.keys(patch).forEach(function(k) { fields[k] = patch[k]; });
	return this.apiPost('settings', null, JSON.stringify(fields), 'application/json').then(function(j) {
		if (!j.error && j.settings) S.settings = j.settings;
	});
};

FileAssistantApp.prototype.showAbout = function() {
	var self = this;
	this.apiGet('about').then(function(j) {
		if (j.error) { self.toast(errText(j), 'error'); return; }
		var body = '<div class="fm-about">'
			+ '<div class="fm-about-logo">' + LOGO + '</div>'
			+ '<div class="fm-about-name">' + _('File Assistant') + '</div>'
			+ '<div class="fm-about-ver">' + _('Version') + ' ' + esc(j.version || '') + '</div>'
			+ '<dl class="fm-dl">'
			+ '<dt>' + _('OpenWrt release') + '</dt><dd>' + esc(j.release || _('Unknown')) + '</dd>'
			+ '<dt>' + _('Package format') + '</dt><dd>' + (j.ipk ? 'ipk (opkg)' : (j.apk ? 'apk' : _('Unknown'))) + '</dd>'
			+ '</dl>'
			+ '<p class="fm-muted">' + _('This page runs as root and can read, change and delete any file on the router. Keep the administrator password safe.') + '</p>'
			+ '<a class="fm-btn fm-btn-ghost" target="_blank" rel="noopener" href="' + esc(j.url || '') + '">' + icon('external') + '<span>GitHub</span></a>'
			+ '<p class="fm-muted fm-license">GPL-3.0-only · © 2026 Arthur97172</p>'
			+ '</div>';
		self.dialog(_('About'), body, [{ label: _('Close'), primary: true, run: function(d) { d.close(); } }]);
	});
};

/*
 * Keep this block last. LuCI evaluates a view file inside a function wrapper,
 * so a top-level return exits it; definitions below the return would never run
 * and the view would fail at render time.
 */
return view.extend({
	render: function() {
		var App = new FileAssistantApp();
		this.app = App;
		return App.build();
	},

	destroy: function() {
		if (this.app)
			this.app.destroy();
	}
});
