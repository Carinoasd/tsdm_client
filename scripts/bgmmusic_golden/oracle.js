// The oracle of the music wall's logic: the plugin's own page script (static/music.js of bgmmusic) run without a
// browser, so that the Dart port (lib/features/bgmmusic/utils/music_logic.dart) is compared with what the web page
// really does.
//
//   node oracle.js <path to static/music.js> <wall.json> <states.json>
//
// prints, for the wall (an answer of do=list) and each state ({view, sort, media, kind, role, src, type, year, q,
// lang}), the cards in order with their numbers, and the facets.
//
// How: the script is one closure that mounts itself on a page. Its text is cut before `boot` (which looks for the
// mount point) and made to return its constructor and helpers instead; the methods (prepare, relPass, cards, facets,
// edSummary, guessEdition, roleTag, relName, workName, artName, artAlt, artistLine, and the views of the pop-ups) are
// then called on a plain object holding `data`, `state` and `lang`, never constructed (the constructor needs a page).
// Three things are replaced, and nothing else:
//   - `cc` (OpenCC, loaded from the network by the page) is the identity: the app converts scripts afterwards with
//     the member's own setting, so the name picked is compared before conversion;
//   - `t` (the texts) answers the key and its arguments (`n_tracks{4}`), so that the output is data, not wording;
//   - `scroller` (arrows around a strip) returns the strip.
// The pop-ups build DOM nodes: a tiny stand-in for `document` records them as plain objects, read back by `page*`.
'use strict';

const fs = require('fs');
const vm = require('vm');

class Node {
	constructor(tag) {
		this.tag = tag; this.attrs = {}; this.children = []; this.className = ''; this.textContent = ''; this.listeners = {};
		this.style = {}; this.hidden = false;
		const self = this;
		this.classList = {
			add(...c) { self.className = (self.className + ' ' + c.join(' ')).trim(); },
			toggle(c, on) {
				const has = self.className.split(' ').includes(c), want = on === undefined ? !has : !!on;
				if (want && !has) self.className = (self.className + ' ' + c).trim();
				if (!want && has) self.className = self.className.split(' ').filter((x) => x !== c).join(' ');
				return want;
			},
		};
	}
	appendChild(c) { this.children.push(c); return c; }
	setAttribute(k, v) { this.attrs[k] = v; }
	addEventListener(ev, fn) { this.listeners[ev] = fn; }
	remove() {}
	set innerHTML(v) { this.children = []; this.textContent = ''; }
	get childNodes() { return this.children; }
	get scrollHeight() { return 0; }
	get clientHeight() { return 0; }
	has(cls) { return this.className.split(' ').includes(cls); }
	/** Every text below, in order. */
	text() { return this.textContent + this.children.map((c) => (c instanceof Node ? c.text() : c.data)).join(''); }
	/** Every node below with the class. */
	all(cls, out = []) {
		for (const c of this.children) if (c instanceof Node) { if (c.has(cls)) out.push(c); c.all(cls, out); }
		return out;
	}
	one(cls) { return this.all(cls)[0] || null; }
}

/** Loads the plugin's script and returns its constructor and helpers. */
function load(musicJs) {
	const text = fs.readFileSync(musicJs, 'utf8');
	const cut = text.lastIndexOf('\tfunction boot()');
	if (cut < 0) throw new Error('music.js: boot() not found, the script changed');
	const src = text.slice(0, cut) +
		'\tcc = function (text) { return text || null; };\n' +
		'\tscroller = function (list) { return list; };\n' +
		'\treturn { App: App, norm: norm, year: year, STORES: STORES, ROLE_ORDER: ROLE_ORDER, ROLE_OF_REL: ROLE_OF_REL, ROLE_OF_TAG: ROLE_OF_TAG, KINDS: KINDS };\n})';
	const ctx = vm.createContext({
		document: { createElement: (tag) => new Node(tag), createTextNode: (data) => ({ data: String(data) }) },
		requestAnimationFrame() {}, setTimeout() {}, location: { hash: '' }, navigator: { language: 'zh-CN' },
	});
	vm.runInContext('var window = this;', ctx);
	const mod = vm.runInContext(src, ctx, { filename: 'music.js' })();
	mod.App.prototype.t = function (k, v) { return k + (v ? '{' + Object.keys(v).map((x) => v[x]).join(',') + '}' : ''); };
	return mod;
}

/** A page object over a wall (prepared by the script's own `prepare`), without the page. */
function mount(mod, wall, details) {
	const app = Object.create(mod.App.prototype);
	app.lang = 'zh-CN';
	app.state = { view: 'rel', sort: 'recent', media: 'all', kind: '', role: '', src: '', type: 0, year: '', q: '' };
	app.base = ''; app.animeUrl = 'plugin.php?id=bgmindex'; app.embed = false; app.editing = false; app.fid = 0;
	app.details = {};
	app.data = app.prepare(JSON.parse(JSON.stringify(wall)));
	app.fetchDetail = function (what, id, cb) { const x = (details || {})[what + id]; cb(x ? JSON.parse(JSON.stringify(x)) : null); };
	app.open = function (kind, id) { app.opened = [kind, id]; };
	app.modal = { hidden: true };
	return app;
}

function setState(app, st) {
	app.lang = st.lang || 'zh-CN';
	app.state = { view: st.view || 'rel', sort: st.sort || 'recent', media: st.media || 'all', kind: st.kind || '', role: st.role || '',
		src: st.src || '', type: st.type || 0, year: st.year || '', q: st.q || '' };
}

/** FNV-1a (32 bits) over the UTF-16 code units of a text: the same few lines in the Dart tests. */
function fnv(s) {
	let h = 0x811c9dc5;
	for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
	return h >>> 0;
}

/** One line per card with everything `cards` says of it. */
function cardLine(c) {
	if (c.kind === 'unsorted') return 'u|' + c.n + '|' + c.threads.map((t) => t.id).join(',');
	return [c.kind, c.o.id, c.n, c.kind === 'rel' ? '' : c.nr, c.lp, c.d || '', c.name].join('|');
}

/** The cards of a state: ids in order (0 for the unsorted card), their numbers, and a digest of every line. */
function cards(app, st) {
	setState(app, st);
	const list = app.cards();
	return { ids: list.map((c) => (c.kind === 'unsorted' ? 0 : c.o.id)), n: list.map((c) => c.n), lines: list.map(cardLine) };
}

function facets(app, st) {
	setState(app, st);
	return app.facets();
}

// ---------------------------------------------------------------- the pop-ups, read back as data

function click(app, node) {
	app.opened = null;
	node.listeners.click({ preventDefault() {} });
	return app.opened ? app.opened[1] : 0;
}

function strip(app, box) {
	return { title: box.one('bgmi-sec-title').text(), items: box.all('bgmm-mini').map((b) => {
		const kids = b.children.filter((c) => c instanceof Node);
		const badge = kids[0].one('bgmi-badge');
		return [click(app, b), kids[1].text(), kids[2].text(), badge ? +badge.text() : 0];
	}) };
}

function threads(box) {
	return box.all('bgmi-t').map((li) => {
		const a = li.one('bgmi-tsubj'), ed = li.all('bgmi-tag').filter((x) => /bgmm-ed-/.test(x.className))[0];
		return [+/tid=(\d+)/.exec(a.attrs.href)[1], ed ? ed.text() : ''];
	});
}

function hero(dlg) {
	const h = dlg.one('bgmi-hero'), info = h.one('bgmi-info');
	return {
		title: info.children[0].text(),
		alts: h.one('bgmi-alt').children.map((c) => c.text()),
		meta: h.one('bgmi-meta').children.map((c) => (c.tag === 'a' ? c.text() + '|' + c.attrs.href : c.text())),
	};
}

function pageRelease(app, sid, lang) {
	app.lang = lang;
	const r = app.data.releases[sid], dlg = new Node('div');
	app.releaseView(dlg, r);
	const out = hero(dlg);
	const chips = dlg.one('bgmi-info').children.filter((c) => c instanceof Node && c.has('bgmi-chips'));
	out.artists = []; out.works = [];
	chips.forEach((box) => { (box.has('bgmm-people') ? out.artists : out.works).push(...box.children.map((c) => [click(app, c), c.text()])); });
	out.eds = dlg.all('bgmm-ed').map((e) => e.children.map((c) => (c instanceof Node ? c.text() : c.data)));
	out.strips = dlg.all('bgmi-seasons').map((b) => strip(app, b));
	const dl = dlg.one('bgmm-dl');
	out.info = [];
	if (dl) for (let i = 0; i < dl.children.length; i += 2) {
		const dd = dl.children[i + 1];
		out.info.push([dl.children[i].text(), dd.text(), dd.children.filter((c) => c instanceof Node && c.tag === 'a').map((a) => click(app, a))]);
	}
	const ol = dlg.one('bgmm-tracks');
	out.tracks = ol ? ol.children.map((li) => {
		if (li.has('disc')) return li.text();
		const nm = li.one('nm'), du = li.one('du');
		return [li.one('no').text(), nm.text(), du ? du.text() : '', nm.tag === 'a' ? click(app, nm) : 0];
	}) : null;
	const titles = dlg.all('bgmi-sec-title').map((x) => x.text());
	out.tracksTitle = titles.filter((x) => /^tracks/.test(x))[0] || '';
	const stores = dlg.one('bgmm-stores');
	out.stores = stores ? stores.children.filter((c) => c.tag === 'a').map((a) => [a.text(), a.attrs.href, a.has('direct')]) : null;
	const offers = dlg.one('bgmm-offers');
	out.offers = offers ? offers.children.map((c) => c.text()) : [];
	const sum = dlg.one('bgmm-summary');
	out.summary = sum ? sum.text() : '';
	out.threads = threads(dlg.one('bgmi-threads'));
	return out;
}

function pageArtist(app, aid, lang) {
	app.lang = lang;
	const dlg = new Node('div');
	app.artistView(dlg, app.data.artists[aid]);
	const out = hero(dlg);
	out.strips = dlg.all('bgmi-seasons').map((b) => strip(app, b));
	out.threads = threads(dlg.one('bgmi-threads'));
	return out;
}

function pageWork(app, sid, lang) {
	app.lang = lang;
	const dlg = new Node('div');
	app.workView(dlg, app.data.works[sid]);
	const out = hero(dlg);
	const jump = dlg.one('bgmm-jump');
	out.jump = jump ? jump.attrs.href : '';
	out.strips = dlg.all('bgmi-seasons').map((b) => strip(app, b));
	return out;
}

module.exports = { load, mount, cards, facets, fnv, pageRelease, pageArtist, pageWork, setState };

if (require.main === module) {
	const [musicJs, wallFile, statesFile] = process.argv.slice(2);
	if (!statesFile) { console.error('usage: node oracle.js <static/music.js> <wall.json> <states.json>'); process.exit(2); }
	const mod = load(musicJs);
	const app = mount(mod, JSON.parse(fs.readFileSync(wallFile, 'utf8')));
	for (const st of JSON.parse(fs.readFileSync(statesFile, 'utf8'))) {
		const c = cards(app, st);
		console.log(JSON.stringify(st));
		c.lines.forEach((l) => console.log('  ' + l));
		console.log('  facets ' + JSON.stringify(facets(app, st)));
	}
}
