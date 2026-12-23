"use strict";

// Only a complete app name in a direct request gets a local launch. Never
// pass dictated paths, URLs, flags or unrecognised strings to the launcher.
const names = [
  "Notes", "Safari", "Google Chrome", "Firefox", "Brave Browser", "Microsoft Edge",
  "Finder", "Mail", "Calendar", "Reminders", "Messages", "Maps", "Photos", "Music",
  "Calculator", "TextEdit", "Preview", "Clock", "Weather", "System Settings",
  "Pages", "Numbers", "Keynote", "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint",
  "Visual Studio Code", "Cursor", "Xcode", "Blender", "Roblox Studio", "Discord",
  "Slack", "Spotify", "ChatGPT", "Claude", "Obsidian", "Figma", "Zoom", "FaceTime",
];
const apps = new Map(names.map(name => [name.toLowerCase(), name]));
for (const [alias, name] of Object.entries({
  chrome: "Google Chrome", "vs code": "Visual Studio Code", vscode: "Visual Studio Code",
  "chat gpt": "ChatGPT", "text edit": "TextEdit", "face time": "FaceTime",
  "apple notes": "Notes", "apple music": "Music", "apple mail": "Mail",
  excel: "Microsoft Excel", powerpoint: "Microsoft PowerPoint",
})) apps.set(alias, name);

function appName(text) {
  return apps.get(String(text).toLowerCase().trim().replace(/\s+/g, " "));
}

function launchRequest(words) {
  const text = String(words).trim().toLowerCase().replace(/\s+/g, " ").replace(/[.!?]+$/, "");
  const match = /^(?:hey glide[, ]+|glide[, ]+)?(?:(?:can|could|would) you )?(?:please )?(?:open|launch|bring up) (.+)$/.exec(text);
  if (!match || /\b(?:or|instead|if|unless|except|actually|wait|no|not|never|cancel|don't)\b/.test(text)) return null;
  const [first, rest] = match[1].split(/,? (?:and|then)\b/, 2);
  const name = appName(first.replace(/(?:,? please| now)$/, ""));
  return name ? { name, only: rest === undefined } : null;
}

module.exports = { appName, launchRequest };
