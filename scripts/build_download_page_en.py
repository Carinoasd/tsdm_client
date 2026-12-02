#!/usr/bin/env python3
"""Build the English download page (download-page/en/index.html) from download-page/index.html.

The Chinese page is the only source. Every Chinese text it shows has an English entry below; the build stops when
one is missing (the Chinese page changed and the table did not follow), so the English page never ships half
translated. Run by download_page.yml before publishing; run it locally to preview.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "download-page" / "index.html"
OUTPUT = ROOT / "download-page" / "en" / "index.html"

PAGES = "https://carinoasd.github.io/tsdm_client/"
ALTSTORE = PAGES + "altstore.json"

CJK = re.compile(r"[　-〿㐀-鿿＀-￯]")

# FAQ entries, by summary. None drops the entry: it only concerns users in mainland China.
FAQ: dict[str, str | None] = {
    "该下载哪个 Android 安装包？": (
        "<summary>Which Android package should I download?</summary>\n"
        "    <p>Almost every phone takes <b>arm64</b>. Very old 32-bit phones take <b>armeabi-v7a</b>. When unsure, take"
        " <b>universal</b>: it is larger but installs on any device. The three packages upgrade over each other.</p>"
    ),
    "两个下载来源有什么区别？": None,
    "在微信 / QQ 里点了没反应？": None,
    "手机提示「有风险」或「未经检测」？": (
        "<summary>Android warns that the app may be unsafe?</summary>\n"
        "    <p>The app is not on any store, so Android warns about installing it. Packages are signed with the forum's"
        " official key under the package name <code>com.tsdm.tsdm_client</code>; choose to install anyway.</p>"
    ),
    "iOS 怎么安装？": (
        "<summary>How do I install it on iOS?</summary>\n"
        "    <p>Needs iOS 13 or later, iPhone or iPad. The IPA is unsigned and not on the App Store: sideload it with"
        " AltStore, SideStore or Sideloadly. AltStore and SideStore can add the source to get later updates:"
        f' <a href="altstore://source?url={ALTSTORE}">Add to AltStore</a> ·'
        f' <a href="sidestore://source?url={ALTSTORE}">Add to SideStore</a>'
        f" (<code>{ALTSTORE}</code>).</p>"
    ),
    "鸿蒙手机能用吗？": (
        "<summary>Does it run on HarmonyOS?</summary>\n"
        "    <p>HarmonyOS 4 and earlier install the Android app. HarmonyOS NEXT is not supported.</p>"
    ),
    "从旧版客户端迁移": (
        "<summary>Moving from the old client</summary>\n"
        "    <p>The old client (kzs.th000.tsdm_client) installs next to this one. In the old client, Settings → Export"
        " data, include account data and set a password → install this app → Import data with the same password →"
        " remove the old client.</p>"
    ),
}

# Exact Chinese text → English, applied in order. Every source text must be found.
TEXT: list[tuple[str, str]] = [
    ('<html lang="zh-CN">', '<html lang="en">'),
    ("<!-- tsdm_client 下载页 ·", "<!-- tsdm_client download page ·"),
    ("<title>天使动漫客户端下载</title>", "<title>TSDM Client download</title>"),
    (
        "天使动漫论坛官方跨平台客户端（Discuz! X5 版）下载：Android、iOS、Windows、macOS、Linux。",
        "Download the official cross-platform client of the TSDM forum (Discuz! X5): Android, iOS, Windows, macOS,"
        " Linux.",
    ),
    ("<h1>天使动漫客户端</h1>", "<h1>TSDM Client</h1>"),
    ("<p>天使动漫论坛官方跨平台客户端 · Discuz! X5 版</p>", "<p>Official cross-platform client of the TSDM forum · Discuz! X5</p>"),
    (
        f'<a class="lang" href="{PAGES}en/" hreflang="en">English</a>',
        f'<a class="lang" href="{PAGES}" hreflang="zh-CN" lang="zh-CN">中文</a>',
    ),
    ('<span id="ver-text">最新版</span>', '<span id="ver-text">Latest</span>'),
    ("'最新版 ' + tag", "'Latest ' + tag"),
    ('<h2 id="main-title">Android 下载</h2>', '<h2 id="main-title">Download for Android</h2>'),
    (
        '<p class="sub" id="main-sub">Android 7.0 及以上 · 点击即开始下载，无需登录</p>',
        '<p class="sub" id="main-sub">Android 7.0 or later · No sign-in needed</p>',
    ),
    ('<span id="btn-main-label">直接下载 APK</span>', '<span id="btn-main-label">Download APK</span>'),
    ('<small id="btn-main-meta">arm64 · 适合绝大多数手机</small>', '<small id="btn-main-meta">arm64 · For most phones</small>'),
    (
        "<li>「直接下载」走国内网盘，与 GitHub 同步，永远是最新版；打不开时换 GitHub。</li>",
        "<li>Downloads come from GitHub Releases and are always the latest version.</li>",
    ),
    (
        "<li>安装时如提示「未知来源」，在弹出的设置里允许本次安装即可。</li>",
        "<li>If Android blocks installs from unknown sources, allow it for your browser in the prompt.</li>",
    ),
    (
        "<li>覆盖安装即可升级，账号与设置都会保留；App 内也能「检测最新版本」。</li>",
        "<li>Install over the old version to upgrade; accounts and settings are kept. The app can also check for"
        " updates itself.</li>",
    ),
    ("<h2>手机扫码下载</h2>", "<h2>Scan to download</h2>"),
    ('<p class="sub">用手机浏览器或相机扫一扫</p>', '<p class="sub">Scan with your phone camera or browser</p>'),
    ('data-qr="direct">直连</button>', 'data-qr="direct">Download</button>'),
    ('data-qr="page">本页</button>', 'data-qr="page">This page</button>'),
    ('<button class="copy" id="copy" type="button">复制链接</button>', '<button class="copy" id="copy" type="button">Copy link</button>'),
    ('<h3 class="sec">全部平台</h3>', '<h3 class="sec">All platforms</h3>'),
    ('<h3 class="sec">常见问题</h3>', '<h3 class="sec">FAQ</h3>'),
    (">更新日志</a>", ">Changelog</a>"),
    (">天使动漫论坛</a>", ">TSDM forum</a>"),
    ('aria-label="请在浏览器中打开"', 'aria-label="Open in browser"'),
    (
        "<p>点击右上角 <b>···</b><br>选择「<b>在浏览器打开</b>」<br>即可下载安装</p>",
        "<p>Tap <b>···</b> at the top right<br>and choose <b>Open in browser</b><br>to download</p>",
    ),
    ('<button type="button" id="wx-close">我知道了</button>', '<button type="button" id="wx-close">Got it</button>'),
    ("var HOME = 'https://app.tsdm39.com/';", f"var HOME = '{PAGES}en/';"),
    # Platform list.
    ("d: '推荐，近几年的 64 位手机都用这个'", "d: 'Recommended, for any recent 64-bit phone'"),
    ("t: 'Android · 通用版', d: '不确定机型时用，体积较大'", "t: 'Android · universal', d: 'Any device, larger download'"),
    ("d: '很旧的 32 位机型'", "d: 'Very old 32-bit phones'"),
    ("d: 'iOS 13+，未签名，需自签安装'", "d: 'iOS 13+, unsigned, sideload it'"),
    ("d: '64 位，解压即用'", "d: '64-bit, unzip and run'"),
    ("d: 'Intel 与 Apple 芯片通用'", "d: 'Intel and Apple silicon'"),
    ("d: '需 libayatana-appindicator3-1'", "d: 'Needs libayatana-appindicator3-1'"),
    # Main card, one per platform.
    (
        "title: 'Android 下载', sub: 'Android 7.0 及以上（鸿蒙 4 及以下也可以）· 点击即开始下载', label: '直接下载 APK',"
        " meta: 'arm64 · 适合绝大多数手机'",
        "title: 'Download for Android', sub: 'Android 7.0 or later · No sign-in needed', label: 'Download APK',"
        " meta: 'arm64 · For most phones'",
    ),
    (
        "title: 'iOS 下载', sub: 'iOS 13 及以上 · 未签名安装包，需用 AltStore / Sideloadly 等工具自签安装', label: '直接下载 IPA'",
        "title: 'Download for iOS', sub: 'iOS 13 or later · Unsigned IPA, sideload it with AltStore, Sideloadly or"
        " similar', label: 'Download IPA'",
    ),
    (
        "title: '电脑版下载', sub: 'Windows 10 / 11 · 64 位，解压后运行 tsdm_client.exe；手机请扫右侧二维码', label: '下载 Windows 版'",
        "title: 'Download for desktop', sub: 'Windows 10 / 11 · 64-bit, unzip and run tsdm_client.exe; scan the QR"
        " code for the phone app', label: 'Download for Windows'",
    ),
    (
        "title: '电脑版下载', sub: 'macOS · Intel 与 Apple 芯片通用；手机请扫右侧二维码', label: '下载 macOS 版'",
        "title: 'Download for desktop', sub: 'macOS · Intel and Apple silicon; scan the QR code for the phone app',"
        " label: 'Download for macOS'",
    ),
    (
        "title: '电脑版下载', sub: 'Linux x64 · 需 libayatana-appindicator3-1；手机请扫右侧二维码', label: '下载 Linux 版'",
        "title: 'Download for desktop', sub: 'Linux x64 · Needs libayatana-appindicator3-1; scan the QR code for the"
        " phone app', label: 'Download for Linux'",
    ),
    # Tips for platforms other than Android.
    (
        "'需要 iOS 13 以上；安装包未签名，需用 AltStore、SideStore、Sideloadly 等工具自签安装。', 'Android 手机请直接在手机浏览器打开本页。'",
        "'Needs iOS 13 or later. The IPA is unsigned: sideload it with AltStore, SideStore or Sideloadly.', 'On an"
        " Android phone, open this page in the phone browser.'",
    ),
    (
        "'「直接下载」走国内网盘，与 GitHub 同步，永远是最新版。', '手机用户扫右侧二维码即可直接下载 Android 版。',"
        " '覆盖安装即可升级，账号与设置都会保留；App 内也能「检测最新版本」。'",
        "'Downloads come from GitHub Releases and are always the latest version.', 'On a phone, scan the QR code to"
        " download the Android app.', 'Install over the old version to upgrade; accounts and settings are kept. The app"
        " can also check for updates itself.'",
    ),
    # Downloads, toasts, list labels.
    ("toast('正在获取下载地址…');", "toast('Getting the download link…');"),
    ("toast('开始下载 ' + it.t);", "toast('Downloading ' + it.t);"),
    ("toast('网盘暂时打不开，改从 GitHub 下载');", "toast('Alice Drive is unavailable, downloading from GitHub');"),
    ('data-dl="\' + it.key + \'">直接下载</a>', 'data-dl="\' + it.key + \'">Download</a>'),
    ('rel="noopener">网盘</a>', 'rel="noopener">Alice Drive</a>'),
    ("<span class=\"cur\">当前系统</span>", "<span class=\"cur\">This device</span>"),
    # QR code.
    ("hint: '扫码直接下载最新版 Android APK'", "hint: 'Scan to download the latest Android APK'"),
    ("hint: '扫码从 GitHub 下载最新版 Android APK'", "hint: 'Scan to download the latest Android APK from GitHub'"),
    ("hint: '扫码在手机上打开本页面'", "hint: 'Scan to open this page on your phone'"),
    ('aria-label="二维码"', 'aria-label="QR code"'),
    ("btn.textContent = '已复制';", "btn.textContent = 'Copied';"),
    ("btn.textContent = '复制链接';", "btn.textContent = 'Copy link';"),
]

FORUM = "https://www.tsdm39.com/"
MEDALS = "https://img.tsdm39.com/img01/medal/10%E6%9C%88/"
MAINTAINER_UID = "2042122"  # Same account as maintainerUid in support_development_dialog.dart.

# Support section, English page only. Rewards follow aboutPage.forumReward in lib/i18n/en.i18n.json.
SPONSOR_CSS = """
.sponsor .sp-top { display: flex; flex-wrap: wrap; gap: 16px; align-items: center; margin-bottom: 14px; }
.sponsor .sp-qr { flex: none; width: 168px; max-width: 100%; height: auto; padding: 8px; background: #fff; border: 1px solid var(--line); border-radius: 12px; }
.sponsor .sp-top div { flex: 1 1 260px; min-width: 0; }
.sponsor p { margin: 0 0 10px; font-size: 14px; }
.sponsor .m { color: var(--muted); }
.sponsor dl { margin: 6px 0 14px; }
.sponsor .tier { display: flex; flex-wrap: wrap; gap: 4px 14px; padding: 10px 0; border-bottom: 1px solid var(--line); font-size: 14px; }
.sponsor .tier:last-child { border-bottom: 0; }
.sponsor dt { flex: 0 0 150px; font-weight: 600; }
.sponsor dd { flex: 1 1 260px; min-width: 0; margin: 0; }
.sponsor dd img { vertical-align: middle; margin: 6px 6px 0 0; }
"""


def tier(amount: str, reward: str) -> str:
    return f'      <div class="tier"><dt>{amount}</dt><dd>{reward}</dd></div>\n'


SPONSOR = (
    '  <h3 class="sec">Support development</h3>\n'
    '  <div class="card sponsor">\n'
    '    <div class="sp-top">\n'
    '      <img class="sp-qr" src="https://tu.ts-dm.net/imgs/2026/11/06e70a988ef7f8dd.jpg" alt="Alipay QR code"'
    ' referrerpolicy="no-referrer" loading="lazy">\n'
    "      <div>\n"
    "        <p>The client is free and open source. Donations support its development and maintenance; every feature"
    " stays available without one.</p>\n"
    '        <p class="m">Scan with Alipay, or save the image and pick it from the album in the Alipay scanner.</p>\n'
    "      </div>\n"
    "    </div>\n"
    "    <p>A donation also earns the rewards of the forum announcement"
    f' <a href="{FORUM}forum.php?mod=viewthread&amp;tid=1266879" target="_blank" rel="noopener">“支援天使”'
    " (Support Angel)</a>, on the same terms for the first ¥200:</p>\n"
    "    <dl>\n"
    + tier(
        "From ¥50",
        "the commemorative rank “梦幻天使”, plus 300 prestige (威望), 1500 angel coins (天使币) and 50 publicity"
        " points (宣传点); other amounts count in multiples of this",
    )
    + tier("From ¥100", "the permanent commemorative medal “瓶中MIKU”")
    + tier("From ¥200", "the rank “梦幻天使2” (check-in credits doubled), plus the medal “瞌睡天使”")
    + tier(
        "Every further ¥100",
        "an anniversary medal or an app sponsor medal, your choice; say which one in your message, otherwise you get"
        " the anniversary medal. The five app sponsor medals are given in order:<br>"
        + "".join(
            f'<img src="{MEDALS}{n}%E7%AB%A0.gif" alt="{a}" referrerpolicy="no-referrer" loading="lazy">'
            for n, a in [("mistral", "Mistral"), ("gpt", "GPT"), ("gemini", "Gemini"), ("grok", "Grok"), ("claude", "Claude")]
        ),
    )
    + tier(
        "All five app sponsor medals",
        "can be exchanged for the app's own title badge:<br>"
        '<img src="https://img.tsdm39.com/img01/title/claude.gif" alt="App title badge" referrerpolicy="no-referrer"'
        ' loading="lazy">',
    )
    + "    </dl>\n"
    "    <p><b>How to claim:</b> when paying, write your forum username (or UID) in the Alipay note, then"
    f' <a href="{FORUM}home.php?mod=space&amp;do=pm&amp;subop=view&amp;touid={MAINTAINER_UID}" target="_blank"'
    ' rel="noopener">send me a private message</a> with the amount and your forum account; once confirmed, the'
    " rewards go to that account.</p>\n"
    "  </div>\n"
)

# Chinese allowed in the English page: the link back to the Chinese page and the forum's own names for the rewards.
ALLOWED = ["中文", "支援天使", "梦幻天使", "瓶中MIKU", "瞌睡天使", "威望", "天使币", "宣传点"]


def build(source: str) -> str:
    out = source
    for zh, en in TEXT:
        if zh not in out:
            raise SystemExit(f"not in download-page/index.html (update the table): {zh}")
        out = out.replace(zh, en)

    for summary, en in FAQ.items():
        block = re.compile(r"\n  <details>\s*<summary>" + re.escape(summary) + r"</summary>.*?</details>", re.S)
        if not block.search(out):
            raise SystemExit(f"FAQ entry not in download-page/index.html (update the table): {summary}")
        out = block.sub("" if en is None else "\n  <details>\n    " + en + "\n  </details>", out, count=1)

    anchor = '  <h3 class="sec">FAQ</h3>'
    if out.count(anchor) != 1 or out.count("</style>") != 1:
        raise SystemExit("FAQ heading or </style> not found once (update the support section)")
    out = out.replace(anchor, SPONSOR + "\n" + anchor).replace("</style>", SPONSOR_CSS.lstrip("\n") + "</style>")

    # Comments that only explain the code to Chinese readers.
    out = re.sub(r"^[ \t]*(?://|/\*).*[㐀-鿿].*\n", "", out, flags=re.M)

    def stripped(line: str) -> str:
        for name in ALLOWED:
            line = line.replace(name, "")
        return line

    left = [line.strip() for line in out.splitlines() if CJK.search(stripped(line))]
    if left:
        raise SystemExit("Chinese left in the English page (update the table):\n" + "\n".join(left[:20]))
    return out


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args(argv)
    html = build(SOURCE.read_text(encoding="utf-8"))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(html, encoding="utf-8")
    print(f"Wrote {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
