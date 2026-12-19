/// What a shortcut does, the key of its description in the list page.
enum KeyboardCommand {
  /// Search page.
  search,

  /// Quick open box.
  quickOpen,

  /// Settings page.
  settings,

  /// Close the dialog on top, or go back.
  back,

  /// Reload the page: the homepage, a forum, a thread, the notifications, and every page with a refresh button in its
  /// app bar (it passes the button's handler to `KeyboardPageActions.onRefresh`). The other pages with only a pull to
  /// refresh do not answer the key, nor do the refresh buttons inside a page's body.
  refresh,

  /// Next floor of a thread.
  nextFloor,

  /// Previous floor of a thread.
  previousFloor,

  /// Next page of a thread or a list.
  nextPage,

  /// Previous page of a thread or a list.
  previousPage,

  /// Reply to the thread.
  reply,

  /// Top of the thread.
  top,

  /// Bottom of the thread.
  bottom,

  /// Copy the link of the thread.
  copyLink,

  /// Next item of a list.
  nextItem,

  /// Previous item of a list.
  previousItem,

  /// Open the item selected.
  openItem,

  /// Send the reply or the post.
  send,

  /// Bold text.
  bold,

  /// Italic text.
  italic,

  /// Underlined text.
  underline,

  /// Close the tab shown.
  closeTab,

  /// Next tab.
  nextTab,

  /// Previous tab.
  previousTab,

  /// The tab of a number.
  selectTab,

  /// Select the thread under the cursor of the index editor, or take it off the selection.
  bgmIndexSelect,

  /// Assign works to the thread under the cursor of the index editor.
  bgmIndexAssign,

  /// Take the best candidate for the thread under the cursor of the index editor (one with no work yet).
  bgmIndexTakeBest,

  /// Exclude the thread under the cursor of the index editor, or restore it on the excluded tab.
  bgmIndexExclude,

  /// Save the works chosen on the index editor's assignment page.
  bgmIndexSave,

  /// Assign releases to the thread under the cursor of the music index editor.
  bgmMusicAssign,

  /// Take the best candidate for the thread under the cursor of the music index editor (one with no release yet).
  bgmMusicTakeBest,

  /// Exclude the thread under the cursor of the music index editor, or restore it on the excluded tab (not a thread
  /// the plugin skipped by itself: its own button matches it again instead).
  bgmMusicExclude,

  /// Save the releases picked on the music index editor's assignment page.
  bgmMusicSave,
}

/// Where a shortcut is in use.
enum KeyboardShortcutGroup {
  /// Every page.
  global,

  /// Thread page.
  thread,

  /// Thread lists.
  list,

  /// The editors.
  editor,

  /// The tabs of the thread beside a list (wide windows).
  tabs,

  /// The editor of the Bangumi index (番剧索引) and its assignment page: the web page's own keys (`mod.js`).
  bgmIndexEditor,

  /// The editor of the music index (音乐索引) and its assignment page: its web page's own keys (`mod.js`), the same
  /// as the Bangumi index's. Its page of one release has none of its own.
  bgmMusicEditor,
}

/// The primary modifier of the platform, shown as Ctrl or Cmd.
const String primaryModifierToken = 'mod';

/// One row of the shortcut list.
class KeyboardShortcutEntry {
  /// Constructor.
  const KeyboardShortcutEntry(this.group, this.command, this.alternatives);

  /// Where it works.
  final KeyboardShortcutGroup group;

  /// What it does.
  final KeyboardCommand command;

  /// The key combinations doing it, each a list of key names ([primaryModifierToken] stands for Ctrl or Cmd).
  final List<List<String>> alternatives;
}

/// Every shortcut of the app, in the order of the list page.
const List<KeyboardShortcutEntry> keyboardShortcutCatalog = [
  KeyboardShortcutEntry(KeyboardShortcutGroup.global, KeyboardCommand.search, [
    [primaryModifierToken, 'F'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.global, KeyboardCommand.quickOpen, [
    [primaryModifierToken, 'K'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.global, KeyboardCommand.settings, [
    [primaryModifierToken, ','],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.global, KeyboardCommand.back, [
    ['Esc'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.global, KeyboardCommand.refresh, [
    ['F5'],
    [primaryModifierToken, 'R'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.nextFloor, [
    ['J'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.previousFloor, [
    ['K'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.nextPage, [
    ['N'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.previousPage, [
    ['P'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.reply, [
    ['R'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.top, [
    ['Home'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.bottom, [
    ['End'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.thread, KeyboardCommand.copyLink, [
    [primaryModifierToken, 'Shift', 'C'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.list, KeyboardCommand.nextItem, [
    ['J'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.list, KeyboardCommand.previousItem, [
    ['K'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.list, KeyboardCommand.openItem, [
    ['Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.list, KeyboardCommand.nextPage, [
    ['N'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.list, KeyboardCommand.previousPage, [
    ['P'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.editor, KeyboardCommand.send, [
    [primaryModifierToken, 'Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.editor, KeyboardCommand.bold, [
    [primaryModifierToken, 'B'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.editor, KeyboardCommand.italic, [
    [primaryModifierToken, 'I'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.editor, KeyboardCommand.underline, [
    [primaryModifierToken, 'U'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.tabs, KeyboardCommand.closeTab, [
    [primaryModifierToken, 'W'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.tabs, KeyboardCommand.nextTab, [
    ['Ctrl', 'Tab'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.tabs, KeyboardCommand.previousTab, [
    ['Ctrl', 'Shift', 'Tab'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.tabs, KeyboardCommand.selectTab, [
    [primaryModifierToken, '1–9'],
  ]),
  // The index editor's keys work while no text field has the focus; Space, Enter and the arrows while no button has it
  // either (they are the button's own keys then). F5 and Ctrl+R are the global refresh.
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.nextItem, [
    ['J'],
    ['↓'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.previousItem, [
    ['K'],
    ['↑'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.bgmIndexSelect, [
    ['Space'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.bgmIndexAssign, [
    ['E'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.bgmIndexTakeBest, [
    ['Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.bgmIndexExclude, [
    ['X'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.nextPage, [
    ['N'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.previousPage, [
    ['P'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.bgmIndexSave, [
    ['Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmIndexEditor, KeyboardCommand.back, [
    ['Esc'],
  ]),
  // The music index editor's keys (`BgmMusicEditPage` and `BgmMusicAssignPage`), under the same conditions as the
  // index editor's above.
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.nextItem, [
    ['J'],
    ['↓'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.previousItem, [
    ['K'],
    ['↑'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.bgmIndexSelect, [
    ['Space'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.bgmMusicAssign, [
    ['E'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.bgmMusicTakeBest, [
    ['Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.bgmMusicExclude, [
    ['X'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.nextPage, [
    ['N'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.previousPage, [
    ['P'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.bgmMusicSave, [
    ['Enter'],
  ]),
  KeyboardShortcutEntry(KeyboardShortcutGroup.bgmMusicEditor, KeyboardCommand.back, [
    ['Esc'],
  ]),
];
