"use strict";
// Menu bars written by hand, as the helper would report them, for the tests of menus.js.
// { File: { "New Tab": "cmd+t newWindowForTab:", … } }: a key, an identifier, "off", "✓", or a menu in a menu.
const CODES = { left: 123, right: 124, down: 125, up: 126, tab: 48, delete: 51 };
function reply(app, bar, pid = 501) {
  const items = [];
  const add = (menu, up) => {
    for (const [t, what] of Object.entries(menu)) {
      const one = { t, ...(up == null ? {} : { u: up }) }, at = items.push(one) - 1;
      if (typeof what === "object") { one.s = 1; add(what, at); continue; }
      for (const word of what.split(" ").filter(Boolean)) {
        if (word === "off") one.off = 1; else if (word === "✓") one.x = "✓"; else if (word.endsWith(":")) one.i = word;
        else { const keys = word.split("+"), key = word.endsWith("++") ? "+" : keys.pop(); one.m = (keys.includes("shift") ? 1 : 0) | (keys.includes("alt") ? 2 : 0) | (keys.includes("ctrl") ? 4 : 0) | (keys.includes("cmd") ? 0 : 8) | (keys.includes("fn") ? 16 : 0); if (CODES[key]) one.k = CODES[key]; else one.c = key.toUpperCase(); }
      }
    }
  };
  add({ Apple: { "About This Mac": "_aboutThisMacRequested:", "System Settings…": "_systemSettingsRequested:", "Force Quit…": "_forceQuitPanelRequested:", Sleep: "_sleepRequested:", "Restart…": "_restartRequested:", "Shut Down…": "_shutDownRequested:", "Lock Screen": "ctrl+cmd+q _lockScreenRequested:", "Log Out Sam…": "shift+cmd+q _logOutRequested:" }, ...bar }, null);
  return { ok: true, app, pid, bundle: `test.${app}`, version: "1", items };
}
const own = (name) => ({ [`About ${name}`]: "orderFrontStandardAboutPanel:", "Settings…": "cmd+,", [`Hide ${name}`]: "cmd+h hide:", "Hide Others": "alt+cmd+h hideOtherApplications:", "Show All": "unhideAllApplications:", [`Quit ${name}`]: "cmd+q terminate:" });
const windows = { Minimize: "cmd+m performMiniaturize:", "Minimize All": "alt+cmd+m miniaturizeAll:", Zoom: "performZoom:", Fill: "ctrl+fn+f _zoomFill:", Center: "ctrl+fn+c _zoomCenter:", "Move & Resize": { Left: "ctrl+fn+left _zoomLeft:", Right: "ctrl+fn+right _zoomRight:", "Top Left": "_zoomTopLeft:", "Left & Right": "ctrl+shift+fn+left _zoomLeftAndRight:", Quarters: "_zoomQuarters:", "Return to Previous Size": "ctrl+fn+r _zoomUntile:" } };
const tabs = { "Show Previous Tab": "ctrl+shift+tab selectPreviousTab:", "Show Next Tab": "ctrl+tab selectNextTab:", "Move Tab to New Window": "moveTabToNewWindow:", "Merge All Windows": "mergeAllWindows:", "Bring All to Front": "arrangeInFront:" };
const speech = { "Start Dictation…": "startDictation:", "Emoji & Symbols": "orderFrontCharacterPalette:" };
const edit = { Undo: "cmd+z undo:", Redo: "shift+cmd+z redo:", Cut: "cmd+x cut:", Copy: "cmd+c copy:", Paste: "cmd+v paste:", "Paste and Match Style": "alt+shift+cmd+v pasteAsPlainText:", Delete: "delete:", "Select All": "cmd+a selectAll:" };

const Finder = reply("Finder", {
  Finder: { ...own("Finder"), "Empty Trash…": "shift+cmd+delete cmdEmptyTrash:" },
  File: { "New Finder Window": "cmd+n", "New Folder": "shift+cmd+n", "New Folder with Selection (3 Items)": "ctrl+cmd+n", "New Tab": "cmd+t newWindowForTab:", Open: "cmd+o", "Close Window": "cmd+w", "Get Info": "cmd+i", Rename: "", Duplicate: "cmd+d", "Make Alias": "ctrl+cmd+a", "Quick Look": "cmd+y", "Compress “Plans”": "", "Move to Trash": "cmd+delete", Eject: "cmd+e", "Share…": "" },
  Edit: { ...edit, ...speech },
  View: { "as Icons": "cmd+1 ✓", "as List": "cmd+2", "as Columns": "cmd+3", "as Gallery": "cmd+4", "Use Stacks": "ctrl+cmd+0 off", "Sort By": { None: "", Name: "", "Date Modified": "", Size: "" }, "Hide Tab Bar": "shift+cmd+t toggleTabBar:", "Hide Sidebar": "ctrl+cmd+s toggleSidebar:", "Show Preview": "shift+cmd+p", "Hide Toolbar": "alt+cmd+t toggleToolbarShown:", "Show Path Bar": "alt+cmd+p", "Show Status Bar": "cmd+/", "Show View Options": "cmd+j", "Enter Full Screen": "fn+f toggleFullScreen:" },
  Go: { Back: "cmd+[", Forward: "cmd+]", "Enclosing Folder": "cmd+up", Recents: "shift+cmd+f", Computer: "shift+cmd+c", AirDrop: "shift+cmd+r", "Go to Folder…": "shift+cmd+g", "Connect to Server…": "cmd+k" },
  Window: { ...windows, ...tabs },
});
const Safari = reply("Safari", {
  Safari: { ...own("Safari"), "Privacy Report…": "", "Clear History…": "clearHistory:" },
  File: { "New Window": "cmd+n", "New Private Window": "shift+cmd+n", "New Tab": "cmd+t", "Open Location…": "cmd+l", "Close Window": "shift+cmd+w", "Close Tab": "cmd+w", "Close Other Tabs": "", "Save As…": "cmd+s", "Export as PDF…": "", "Print…": "cmd+p printDocument:", "Share…": "" },
  Edit: { ...edit, Find: { "Find…": "cmd+f", "Find Next": "cmd+g", "Find Previous": "shift+cmd+g" }, ...speech },
  View: { "Show Favorites Bar": "shift+cmd+b", "Hide Tab Bar": "shift+cmd+t", "Show Sidebar": "shift+cmd+l toggleSidebar:", "Show Reader": "shift+cmd+r off", "Reload Page From Origin": "alt+cmd+r", "Actual Size": "cmd+0 off", "Zoom In": "cmd++", "Zoom Out": "cmd+-", "Enter Full Screen": "fn+f toggleFullScreen:" },
  History: { "Show All History": "cmd+y", Back: "cmd+[", Forward: "cmd+]", "Reopen Last Closed Tab": "shift+cmd+t", "Cooking with rice": "", "Show Sidebar tips": "", "Clear History…": "clearHistory:" },
  Bookmarks: { "Edit Bookmarks": "alt+cmd+b", "Add Bookmark…": "cmd+d", Recipes: "", "Mute lists": "" },
  Develop: { "Allow JavaScript from Apple Events": "", "Empty Caches": "alt+cmd+e", "Show Web Inspector": "alt+cmd+i" },
  Window: { ...windows, "Pin Tab": "", "Duplicate Tab": "", "Mute This Tab": "", ...tabs },
});
const TextEdit = reply("TextEdit", {
  TextEdit: own("TextEdit"),
  File: { New: "cmd+n newDocument:", "Open…": "cmd+o openDocument:", Close: "cmd+w performClose:", "Save…": "cmd+s saveDocument:", Duplicate: "shift+cmd+s duplicateDocument:", "Rename…": "renameDocument:", "Export as PDF…": "", "Page Setup…": "shift+cmd+p runPageLayout:", "Print…": "cmd+p printDocument:" },
  Edit: { ...edit, "Spelling and Grammar": { "Show Spelling and Grammar": "showGuessPanel:", "Check Spelling While Typing": "✓", "Correct Spelling Automatically": "" }, Transformations: { "Make Upper Case": "uppercaseWord:", "Make Lower Case": "lowercaseWord:", Capitalize: "capitalizeWord:" }, Speech: { "Start Speaking": "startSpeaking:", "Stop Speaking": "stopSpeaking: off" }, ...speech },
  Format: { Font: { "Show Fonts": "cmd+t", Bold: "cmd+b", Italic: "cmd+i", Underline: "cmd+u underline:", Strikethrough: "", Bigger: "cmd++", Smaller: "cmd+-", "Show Colors": "shift+cmd+c" }, Text: { "Align Left": "cmd+{", Center: "cmd+|", "Align Right": "cmd+}", "Show Ruler": "cmd+r toggleRuler:" }, "Make Plain Text": "shift+cmd+t", "Wrap to Page": "shift+cmd+w", "Allow Hyphenation": "" },
  View: { "Actual Size": "cmd+0", "Zoom In": "shift+cmd+.", "Zoom Out": "shift+cmd+,", "Word Wrap": "✓", "Line Numbers": "", "Use Dark Background for Windows": "", "Enter Full Screen": "fn+f toggleFullScreen:" },
  Window: { ...windows, ...tabs },
});
const Notizen = reply("Notes", {
  Notizen: { "Über Notizen": "", "Andere ausblenden": "alt+cmd+h hideOtherApplications:", "Notizen beenden": "cmd+q terminate:" },
  Ablage: { "Neuer Ordner": "shift+cmd+n", "Als PDF exportieren …": "", "Notiz sperren": "", Drucken: "cmd+p printDocument:", "Notiz löschen": "" },
  Darstellung: { "Seitenleiste ausblenden": "ctrl+cmd+s toggleSidebar:", "Symbolleiste anpassen …": "runToolbarCustomizationPalette:" },
  Fenster: { Links: "ctrl+fn+left _zoomLeft:", "Alle Fenster zusammenführen": "mergeAllWindows:" },
});
module.exports = { reply, Finder, Safari, TextEdit, Notizen };
