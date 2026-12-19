// Makes the golden files of the music wall's logic: made-up walls from a seeded generator, a matrix of states, and
// what the plugin's own script answers for them (oracle.js).
//
//   node make_golden.js <path to static/music.js> <output folder: test/data/bgmmusic of the app>
//
// writes logic_wall_main.json, logic_wall_ascii.json (answers of do=list), logic_cards_main.json,
// logic_cards_ascii.json (states with the cards and facets expected) and logic_pages.json (details and what the
// pop-ups of releases, artists and works list). Everything is made up here; nothing comes from the plugin's seed.
// The same seed gives the same files: a diff after a new plugin version is a change of the plugin's behaviour.
'use strict';

const fs = require('fs');
const path = require('path');
const oracle = require('./oracle.js');

function rng(seed) {
	let a = seed >>> 0;
	const next = function () {
		a = (a + 0x6d2b79f5) >>> 0;
		let t = a;
		t = Math.imul(t ^ (t >>> 15), t | 1);
		t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
		return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
	};
	next.int = (n) => Math.floor(next() * n);
	next.pick = (list) => list[next.int(list.length)];
	next.chance = (p) => next() < p;
	next.some = (list, n) => { const c = list.slice(), out = []; while (out.length < n && c.length) out.push(c.splice(next.int(c.length), 1)[0]); return out; };
	return next;
}

const KANA = ['ほし', 'そら', 'ゆめ', 'かぜ', 'ひかり', 'うた', 'はな', 'うみ', 'つき', 'あめ', 'ミライ', 'ハルカ', 'キセキ', 'メロディ', 'リズム'];
const LATIN = ['Star', 'Light', 'Dream', 'Blue', 'Echo', 'Night', 'Sky', 'Rain', 'Song', 'Wave', 'Alpha', 'Nova'];
const HAN = ['星', '夜', '风', '歌', '梦', '花', '海', '光', '示例', '单曲', '旋律', '未来', '奇迹', '雨', '月'];
const MARK = ['!', '?', ' ~', '・', '☆', ': ', ' -', '', '', '', ''];
const RELATIONS = ['片头曲', '片尾曲', '插入歌', '原声集', '主题歌', '角色歌', '印象曲', '广播剧', '三次元', '演出', '其他', ''];
const TAGS = ['OP', 'ED', 'IN', 'OST', '原声', '插入歌', '角色歌', 'Album', 'Single', 'EP', 'J-POP', '动画', '2020'];
const PLATFORMS = ['日剧', '电视剧', '演出', '演唱会', '电影', '', '欧美剧', '剧集'];
const DAYS = ['01-01', '03-15', '07-07', '10-21', '12-24'];

function date(r, from, to) { return (from + r.int(to - from + 1)) + '-' + r.pick(DAYS); }

function mainWall() {
	const r = rng(20261219);
	const artists = {}, works = {}, releases = {}, threads = [];
	for (let i = 1; i <= 36; i++) {
		const name = r.pick(KANA) + r.pick(['', ' ']) + r.pick(LATIN) + (i % 9 === 0 ? ' ' + i : '');
		const a = { id: 10 + i * 3, name: i % 12 === 5 ? '' : name, cn: r.chance(0.4) ? r.pick(HAN) + r.pick(HAN) + i : '', img: '' };
		if (i % 12 === 5) a.cn = '歌手' + i;
		if (i === 7) a.cn = a.name;
		artists[a.id] = a;
	}
	for (let i = 1; i <= 44; i++) {
		const roll = r.int(20), tp = roll < 10 ? 2 : roll < 14 ? 4 : roll < 19 ? 6 : 1;
		const w = { id: 500 + i * 11, tp: tp, ja: r.pick(KANA) + 'の' + r.pick(KANA) + (i % 7 === 0 ? '!' : ''), cn: r.chance(0.7) ? r.pick(HAN) + '之' + r.pick(HAN) + i : '',
			tw: r.chance(0.3) ? r.pick(HAN) + '的' + r.pick(HAN) + i : '', hk: '', en: r.chance(0.4) ? r.pick(LATIN) + ' of ' + r.pick(LATIN) + ' ' + i : '',
			ro: r.chance(0.3) ? 'Romaji' + r.pick(LATIN) + i : '', pf: tp === 2 ? 'TV' : tp === 4 ? 'PC' : r.pick(PLATFORMS), d: r.chance(0.7) ? date(r, 2012, 2024) : '', img: '' };
		if (i % 6 === 0) w.idx = 40 + (i % 3);
		works[w.id] = w;
	}
	const aids = Object.keys(artists).map(Number), wids = Object.keys(works).map(Number);
	const rels = [];
	const N = 215;
	for (let i = 0; i < N; i++) {
		const id = i >= N - 6 ? 3000000000 + (i - N + 6) * 17 : 1000 + i * 7 + r.int(5);
		const roll = r.int(25), tp = roll < 20 ? 3 : roll < 23 ? 6 : 1;
		const kroll = r.int(20);
		let k = tp === 6 ? 'live' : kroll < 9 ? 'single' : kroll < 14 ? 'album' : kroll < 17 ? 'ost' : '';
		if (i % 41 === 0) k = tp === 6 ? '' : 'live';
		const rel = { id: id, tp: tp, ja: r.pick(r.chance(0.5) ? KANA : LATIN) + r.pick(MARK) + r.pick(r.chance(0.5) ? KANA : LATIN) + (r.chance(0.3) ? ' ' + r.pick(LATIN) : ''),
			cn: r.chance(0.45) ? r.pick(HAN) + r.pick(HAN) + r.pick(['', '！', ' ']) + r.pick(HAN) : '', pf: '', d: r.chance(0.86) ? date(r, 2015, 2024) : '', img: '',
			src: 'bgm', url: '', tg: r.some(TAGS, r.pick([0, 0, 1, 1, 2, 3])), ar: r.some(aids, r.pick([0, 1, 1, 1, 2, 3, 4])), w: [], k: k, eds: [], in: [] };
		if (id >= 3000000000) { rel.src = r.pick(['mb', 'ototoy', 'manual', 'shop', 'sonyselect']); rel.url = i % 2 ? 'https://example.com/release/' + id : 'javascript:void(0)'; }
		if (r.chance(0.08)) rel.ar.push(99999);
		r.some(wids, r.pick([0, 0, 1, 1, 1, 2, 3])).forEach((w) => rel.w.push([w, r.pick(RELATIONS)]));
		if (r.chance(0.07)) rel.w.push([88888, '片头曲']);
		const ne = r.pick([0, 0, 0, 1, 2, 2, 3]);
		for (let e = 0; e < ne; e++) rel.eds.push({ k: e % 2 ? 'dl' : r.pick(['cd', 'dl']), d: r.chance(0.8) ? (rel.d ? rel.d.slice(0, 5) : '2020-') + r.pick(DAYS) : '', tn: r.pick([0, 1, 2, 4, 12]), q: r.pick(['CD', 'CD · 24bit/96kHz', '24bit/48kHz', 'AAC', '']), src: ['bgm'] });
		rels.push(rel);
	}
	// the same song filed several times: same name (as norm sees it) and first artist, all singles
	const groups = [];
	for (let g = 0; g < 14; g++) {
		const base = rels[5 + g * 13], n = g % 4 === 0 ? 3 : 2;
		base.k = 'single';
		if (!base.ar.length || base.ar[0] === 99999) base.ar = [aids[g]];
		const members = [base];
		for (let c = 1; c < n; c++) {
			const other = rels[6 + g * 13 + c];
			other.k = 'single';
			other.ja = c === 1 ? base.ja.toUpperCase() + ' !!' : base.ja.replace(/ /g, '').toLowerCase();
			other.ar = [base.ar[0]].concat(r.some(aids, 1).filter((a) => a !== base.ar[0]));
			if (g % 3 === 0) other.d = base.d;
			members.push(other);
		}
		groups.push(members);
	}
	// near misses, which are no group: another first artist; an album; a single without threads
	rels[190].k = 'single'; rels[191].k = 'single'; rels[191].ja = rels[190].ja; rels[190].ar = [aids[1]]; rels[191].ar = [aids[2], aids[1]];
	rels[193].k = 'single'; rels[194].k = 'album'; rels[194].ja = rels[193].ja; rels[194].ar = rels[193].ar = [aids[3]];
	rels[196].k = 'single'; rels[197].k = 'single'; rels[197].ja = rels[196].ja; rels[197].ar = rels[196].ar = [aids[4]];
	const noThreads = new Set([rels[197].id, rels[30].id, rels[77].id, rels[140].id]);
	rels.forEach((x, i) => { if (i % 9 === 4) x.in = r.some(rels, 2).map((y) => y.id).filter((y) => y !== x.id).concat(i % 18 === 4 ? [77777] : []); });

	const T = 470;
	const pool = rels.filter((x) => !noThreads.has(x.id));
	const grouped = [].concat(...groups);
	for (let i = 0; i < T; i++) {
		let sids;
		const roll = r.int(100);
		if (i < grouped.length * 2) sids = [grouped[i % grouped.length].id];
		else if (roll < 6) sids = [];
		else if (roll < 12) sids = r.some(pool, 2).map((x) => x.id);
		else if (roll < 15) sids = [r.pick(pool).id, 66666];
		else sids = [pool[Math.floor(pool.length * Math.pow(r(), 1.6))].id];
		if (i % 97 === 3) sids = [groups[i % groups.length][0].id, groups[i % groups.length][1].id];
		const m = r.int(20), media = m < 15 ? 'audio' : m < 18 ? 'mv' : 'live';
		const d = 1600000000 + r.int(400) * 86400, lp = d + r.pick([0, 3600, 86400, 86400, 864000]) * r.int(4);
		const rel = sids.length ? rels.find((x) => x.id === sids[0]) : null;
		const t = { id: 50000 + i * 3, f: r.pick([2, 2, 3]), t: r.pick([0, 1, 1, 2, 3, 4]), s: '[' + r.pick(['自购', 'WEB', 'CD', '搬运', 'Hi-Res']) + '] ' + (rel && r.chance(0.6) ? rel.ja : r.pick(KANA) + ' ' + r.pick(LATIN)) + r.pick([' FLAC', ' MP3 320K', ' [24bit]', '', '']),
			d: d, lp: lp, m: media, sids: sids };
		if (r.chance(0.3)) { t.rd = '20' + (15 + r.int(10)) + '-' + r.pick(DAYS); }
		if (r.chance(0.35)) { t.mb = r.pick([8, 30, 45, 120, 400, 1300]); t.hr = r.chance(0.3) ? 1 : 0; t.fm = r.pick([['FLAC'], ['MP3'], ['AAC', '320K'], ['FLAC', '24bit/96kHz']]); }
		threads.push(t);
	}
	threads.sort((a, b) => b.lp - a.lp || a.id - b.id);
	rels.forEach((x) => { releases[x.id] = x; });
	return { v: 1, gen: 1700000000, admin: 1, pending: 3, edit: { url: 'plugin.php?id=bgmmusic:mod', fids: [2] }, forum: { fid: 0, name: '' },
		forums: { 2: '音乐区', 3: 'MV 区' }, types: { 1: 'FLAC', 2: 'MP3', 3: 'Hi-Res', 4: 'MV' }, threads: threads, releases: releases, artists: artists, works: works, ver: '7.3' };
}

/** A small wall whose every name is lower-case Latin letters, digits and blanks: the order by name can be compared. */
function asciiWall() {
	const r = rng(1652);
	const W = ['amber', 'birch', 'cedar', 'delta', 'ember', 'fjord', 'grove', 'haze', 'iris', 'jade', 'kite', 'lumen', 'moss', 'north', 'opal', 'pine', 'quartz', 'reef', 'sand', 'tide'];
	const name = (i) => (i % 8 === 0 ? (i % 16 ? '7 ' : '24 ') : '') + r.pick(W) + r.pick(['', ' ']) + r.pick(W) + ' ' + i;
	const artists = {}, works = {}, releases = {}, threads = [];
	for (let i = 1; i <= 14; i++) artists[i] = { id: i, name: name(i), cn: i % 3 ? '' : name(i + 100), img: '' };
	for (let i = 1; i <= 12; i++) works[100 + i] = { id: 100 + i, tp: r.pick([2, 4, 6]), ja: name(i), cn: i % 2 ? name(i + 200) : '', tw: i % 3 ? '' : name(i + 300), hk: '', en: i % 4 ? name(i + 400) : '', ro: i % 5 ? '' : name(i + 500), pf: 'TV', d: date(r, 2018, 2022), img: '' };
	for (let i = 1; i <= 60; i++) {
		releases[200 + i] = { id: 200 + i, tp: 3, ja: name(i), cn: i % 3 === 0 ? name(i + 600) : '', pf: '', d: date(r, 2018, 2022), img: '', src: 'bgm', url: '', tg: r.some(['OP', 'ED', 'Album'], r.int(2)),
			ar: r.some(Object.keys(artists).map(Number), r.pick([0, 1, 2])), w: r.some(Object.keys(works).map(Number), r.pick([0, 1, 2])).map((w) => [w, r.pick(['片头曲', '片尾曲', ''])]), k: r.pick(['single', 'album', 'ost', '']), eds: [], in: [] };
	}
	for (let i = 0; i < 130; i++) {
		const d = 1650000000 + r.int(300) * 86400;
		threads.push({ id: 9000 + i, f: 2, t: r.pick([0, 1, 2]), s: 'thread ' + r.pick(W) + ' ' + i, d: d, lp: d + r.int(50) * 3600, m: r.pick(['audio', 'audio', 'mv', 'live']), sids: i % 23 === 0 ? [] : [200 + 1 + r.int(60)] });
	}
	threads.sort((a, b) => b.lp - a.lp || a.id - b.id);
	return { v: 1, gen: 1700000000, admin: 0, pending: 0, edit: null, forum: { fid: 2, name: 'music' }, forums: [], types: { 1: 'lossless', 2: 'lossy' }, threads: threads, releases: releases, artists: artists, works: works, ver: '1.1' };
}

const VIEWS = ['rel', 'art', 'work'], LANGS = ['zh-CN', 'zh-TW', 'en'];

function mainStates(wall) {
	const r = rng(1654);
	const rels = Object.keys(wall.releases).map((k) => wall.releases[k]);
	const arts = Object.keys(wall.artists).map((k) => wall.artists[k]), works = Object.keys(wall.works).map((k) => wall.works[k]);
	const years = Array.from(new Set(rels.map((x) => x.d.slice(0, 4)).filter(Boolean))).sort();
	const withCn = rels.filter((x) => x.cn), withEn = works.filter((x) => x.en), withTw = works.filter((x) => x.tw), withRo = works.filter((x) => x.ro);
	const queries = [
		rels[3].ja, rels[40].ja.toUpperCase(), ' ' + rels[80].ja.split('').join(' ') + ' ', withCn[2].cn, withCn[9].cn.slice(1), arts[4].name, arts[11].name.toLowerCase().slice(0, 5),
		arts.filter((a) => a.cn)[1].cn, works[5].ja, works.filter((w) => w.cn)[3].cn, withEn[1].en, withEn[2].en.toUpperCase().replace(/ /g, '-'), withTw[0].tw, withRo[0].ro,
		// across the end of one name and the start of the next: the page's `norm` removes the separator
		withCn[5].ja.replace(/[^A-Za-z\u3040-\u30ff]/g, '').slice(-2) + withCn[5].cn.slice(0, 1),
		'自购', 'web', '24bit', 'mp3 320k', wall.threads[10].s, 'star', 'ほし', 'zzzz', '   ', '!!!', '星',
	];
	const single = [];
	['audio', 'mv', 'live'].forEach((v) => single.push({ media: v }));
	['single', 'album', 'ost', 'live'].forEach((v) => single.push({ kind: v }));
	['OP', 'ED', 'IN', 'THEME', 'OST', 'CHAR', 'IMAGE', 'DRAMA', 'LIVE', 'ALBUM', 'SINGLE'].forEach((v) => single.push({ role: v }));
	['anime', 'game', 'drama', 'movie', 'live', 'none'].forEach((v) => single.push({ src: v }));
	[1, 2, 3, 4, 9].forEach((v) => single.push({ type: v }));
	years.concat(['1999']).forEach((v) => single.push({ year: v }));
	queries.forEach((v) => single.push({ q: v }));
	const combos = [];
	for (let i = 0; i < 44; i++) {
		const f = {};
		if (r.chance(0.35)) f.media = r.pick(['audio', 'mv', 'live']);
		if (r.chance(0.3)) f.kind = r.pick(['single', 'album', 'ost', 'live']);
		if (r.chance(0.25)) f.role = r.pick(['OP', 'ED', 'IN', 'OST', 'LIVE', 'SINGLE']);
		if (r.chance(0.25)) f.src = r.pick(['anime', 'game', 'drama', 'movie', 'live', 'none']);
		if (r.chance(0.3)) f.type = r.pick([1, 2, 3, 4]);
		if (r.chance(0.2)) f.year = r.pick(years);
		if (r.chance(0.3)) f.q = r.pick(['star', 'ほし', '自购', 'flac', '星', 'light', 'cd']);
		if (Object.keys(f).length) combos.push(f);
	}
	const states = [];
	// name is left out: these names are not plain ASCII and the browser's pinyin collation is not ported
	const SORTS = ['recent', 'date', 'count'];
	VIEWS.forEach((view) => SORTS.forEach((sort) => states.push({ view: view, sort: sort })));
	['zh-TW', 'en'].forEach((lang) => VIEWS.forEach((view) => states.push({ view: view, sort: 'recent', lang: lang })));
	single.forEach((f, i) => {
		states.push(Object.assign({ view: 'rel', sort: SORTS[i % 3], lang: LANGS[i % 3] }, f));
		states.push(Object.assign({ view: VIEWS[1 + (i % 2)], sort: SORTS[(i + 1) % 3], lang: LANGS[(i + 2) % 3] }, f));
	});
	combos.forEach((f, i) => states.push(Object.assign({ view: VIEWS[i % 3], sort: SORTS[(i >> 1) % 3], lang: LANGS[i % 3] }, f)));
	return { states: states, filters: [{}].concat(single, combos) };
}

function asciiStates() {
	const states = [];
	VIEWS.forEach((view) => LANGS.forEach((lang) => states.push({ view: view, sort: 'name', lang: lang })));
	VIEWS.forEach((view) => ['recent', 'date', 'count'].forEach((sort) => states.push({ view: view, sort: sort })));
	[{ media: 'mv' }, { kind: 'album' }, { role: 'OP' }, { q: 'cedar' }, { type: 2, q: 'thread' }, { src: 'none' }, { year: '2020' }].forEach((f, i) => {
		VIEWS.forEach((view) => states.push(Object.assign({ view: view, sort: 'name', lang: LANGS[i % 3] }, f)));
	});
	return { states: states, filters: [{}, { media: 'mv' }, { q: 'cedar' }, { type: 2, q: 'thread' }] };
}

function compactFacets(f) { return f; }

function cardsFile(mod, wall, plan) {
	const app = oracle.mount(mod, wall);
	return {
		cards: plan.states.map((st) => { const c = oracle.cards(app, st); return [st, c.ids, c.n, oracle.fnv(c.lines.join('\n'))]; }),
		facets: plan.filters.map((f) => [f, compactFacets(oracle.facets(app, f))]),
	};
}

/** Made-up details (answers of do=release and do=artist) for some releases of the main wall, and the pop-ups. */
function pages(mod, wall) {
	const r = rng(1655);
	const plain = oracle.mount(mod, wall), data = plain.data;
	const rels = Object.keys(data.releases).map((k) => data.releases[k]);
	const singles = rels.filter((x) => x.k === 'single' && x.threads.length);
	const mains = rels.filter((x) => x.versions), hidden = rels.filter((x) => x.hidden);
	const chosen = [];
	const take = (x) => { if (x && chosen.indexOf(x) < 0) chosen.push(x); };
	take(mains[0]); take(mains[1]); take(hidden[0]); take(hidden[3]);
	rels.filter((x) => x.in.length && x.threads.length).slice(0, 2).forEach(take);
	rels.filter((x) => x.eds.length >= 2 && x.threads.length >= 2).slice(0, 3).forEach(take);
	rels.filter((x) => x.id >= 3000000000).slice(0, 3).forEach(take);
	rels.filter((x) => x.k === 'album' && x.ar.length && x.threads.length).slice(0, 3).forEach(take);
	rels.filter((x) => !x.ar.length && x.threads.length).slice(0, 1).forEach(take);
	const details = {};
	const person = (id, name, cn) => ({ id: id, name: name, cn: cn || '' });
	chosen.forEach((x, i) => {
		if (i % 7 === 6) return; // no answer for this one: the pop-up shows the wall's part only
		const A = data.artists, own = x.ar.map((a) => person(a, A[a].name, A[a].cn));
		const d = { id: x.id, summary: i % 3 ? '示例简介 ' + i + '\n第二行' : '', info: {}, credits: {}, tracks: [], stores: {}, aliases: [] };
		if (own.length) d.credits['艺术家'] = own;
		if (i % 2) d.credits['作曲'] = [person(700000 + i, 'Alice'), person(0, '', 'Bob 中文')].concat(own.slice(0, 1));
		if (i % 4 === 1) d.credits['厂牌'] = [person(700100, 'Example Records')];
		d.info['厂牌'] = ['Example Label', 'Second Label'];
		if (i % 3 === 0) d.info['版本特性'] = ['CD'];
		if (i % 3 === 1) { d.info['价格'] = ['¥1,200']; d.info['播放时长'] = ['12:34']; d.info['发售日'] = ['2020-01-01']; }
		if (i % 5 === 2) d.info['会场'] = ['示例会场'];
		if (i % 4 === 3) d.info = [];
		// tracks: some named as singles of the wall (same artist, another artist, no artist, a hidden version)
		const names = r.some(singles, 4).map((s) => s.ja).concat(singles.filter((s) => s.ar.some((a) => x.ar.indexOf(a) >= 0)).slice(0, 3).map((s) => s.ja.toUpperCase() + '?'),
			hidden.slice(0, 1).map((s) => s.ja), ['示例曲 ' + i, 'Carol の うた', '!!!']);
		if (i % 4 !== 2) {
			const discs = i % 3 === 0 ? 2 : 1;
			names.forEach((n, j) => d.tracks.push([discs === 2 && j >= 5 ? 2 : 1, discs === 2 && j >= 5 ? j - 4 : j + 1, n, j % 4 === 0 ? '中文名 ' + j : '', j % 3 ? '3:' + (10 + j) : '']));
		}
		const st = d.stores;
		if (i % 2 === 0) st.mb = { url: 'https://example.com/mb/' + x.id, catno: i % 4 ? 'EXMP-' + i : '', barcode: i % 3 ? '49000000' + i : '', media: 'CD', tracks: 4, date: '2020-01-01' };
		if (i % 3 === 0) st.apple = { url: 'https://example.com/apple/' + x.id, art: '', tracks: 4, price: '¥1,528', date: '2020-01-02' };
		if (i % 3 === 1) st.apple = { url: 'https://example.com/a b', tracks: 0, price: '', date: '' };
		if (i % 4 === 1) st.discogs = { url: 'https://example.com/discogs/' + x.id, media: 'CD', tracks: 4, date: '2020' };
		if (i % 4 === 2) st.mora = { url: 'https://example.com/mora/' + x.id, img: '', tracks: i % 8 === 2 ? 4 : 0, editions: [{ q: 'AAC', price: 250 }, { q: 'Hi-Res 24bit/96kHz', price: '540' }] };
		if (i % 4 === 3) st.mora = { url: 'javascript:alert(1)', tracks: 3 };
		if (i % 4 === 2 || i % 5 === 0) st.ototoy = { url: i % 5 ? 'https://example.com/ototoy/' + x.id : '', img: '', q: i % 5 ? '24bit/96kHz' : '', codecs: i % 5 ? ['FLAC', 'ALAC'] : [], tracks: i % 5 ? 3 : 0, date: i % 5 ? '2020-02-02' : '', list: ['配信曲 A', singles[i % singles.length].ja, '配信曲 C'] };
		if (i % 5 === 3) st.bandcamp = { url: 'https://example.com/bandcamp/' + x.id, price: '$7', tracks: 5, date: '2021-03-04' };
		if (i % 5 === 4) st.sonyselect = { url: 'https://example.com/sony/' + x.id, q: 'Hi-Res', price: '¥30', tracks: 6 };
		if (i % 6 === 5) d.stores = [];
		details['release' + x.id] = d;
	});
	const arts = Object.keys(data.artists).map((k) => data.artists[k]).sort((a, b) => b.rels.length - a.rels.length || a.id - b.id);
	const artistIds = arts.slice(0, 4).map((a) => a.id).concat(arts.filter((a) => !a.name || a.cn === a.name).map((a) => a.id), [data.artists[hidden[0].ar[0]].id]);
	artistIds.forEach((id, i) => { if (i % 3) details['artist' + id] = { id: id, summary: '示例艺术家 ' + id }; });
	const works = Object.keys(data.works).map((k) => data.works[k]).sort((a, b) => b.rels.length - a.rels.length || a.id - b.id);
	const workIds = works.slice(0, 5).map((w) => w.id).concat(works.filter((w) => w.idx && w.rels.length).slice(0, 2).map((w) => w.id), works.filter((w) => !w.rels.length).slice(0, 1).map((w) => w.id));
	const app = oracle.mount(mod, wall, details);
	const uniq = (list) => Array.from(new Set(list));
	return {
		details: details,
		releases: chosen.map((x, i) => [x.id, LANGS[i % 3], oracle.pageRelease(app, x.id, LANGS[i % 3])]),
		artists: uniq(artistIds).map((id, i) => [id, LANGS[i % 3], oracle.pageArtist(app, id, LANGS[i % 3])]),
		works: uniq(workIds).map((id, i) => [id, LANGS[i % 3], oracle.pageWork(app, id, LANGS[i % 3])]),
	};
}

function main() {
	const [musicJs, outDir] = process.argv.slice(2);
	if (!outDir) { console.error('usage: node make_golden.js <static/music.js> <test/data/bgmmusic>'); process.exit(2); }
	const mod = oracle.load(musicJs);
	// what the plugin's script reads as empty when it is absent is left out, to keep the files small
	const slim = (wall) => {
		Object.keys(wall.releases).forEach((k) => {
			const x = wall.releases[k];
			['pf', 'img', 'url'].forEach((f) => { if (x[f] === '') delete x[f]; });
			if (x.src === 'bgm') delete x.src;
			['tg', 'ar', 'eds', 'in'].forEach((f) => { if (!x[f].length) delete x[f]; });
			(x.eds || []).forEach((e) => { delete e.src; if (e.q === '') delete e.q; });
		});
		Object.keys(wall.works).forEach((k) => { const x = wall.works[k]; ['tw', 'hk', 'en', 'ro', 'img'].forEach((f) => { if (x[f] === '') delete x[f]; }); });
		Object.keys(wall.artists).forEach((k) => { delete wall.artists[k].img; });
		return wall;
	};
	const write = (name, value) => { const text = JSON.stringify(value) + '\n'; fs.writeFileSync(path.join(outDir, name), text); return Buffer.byteLength(text); };
	const main = slim(mainWall()), ascii = slim(asciiWall());
	let total = 0;
	total += write('logic_wall_main.json', main);
	total += write('logic_wall_ascii.json', ascii);
	total += write('logic_cards_main.json', cardsFile(mod, main, mainStates(main)));
	total += write('logic_cards_ascii.json', cardsFile(mod, ascii, asciiStates()));
	total += write('logic_pages.json', pages(mod, main));
	console.log('written ' + total + ' bytes');
}

main();
