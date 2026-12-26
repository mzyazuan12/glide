# The code

Which file does what. Back to the [front page](../README.md).

| File | What it does |
|---|---|
| `native/app/Companion.swift`, `Notch.swift`, `NotchView.swift` | the notch and what it shows when |
| `native/app/Panel.swift`, `Pages.swift`, `Setup.swift`, `Parts.swift` | the pages inside it and the first-time setup |
| `native/app/Pointer.swift`, `Shapes.swift`, `Motion.swift` | the pointer that follows you, and its shapes |
| `native/app/Shortcut.swift`, `Keys.swift` | the shortcut, and which keys other apps use |
| `native/app/Ears.swift`, `Words.swift`, `Learning.swift` | listening, the words it knows, learning from your corrections |
| `native/app/QuickEars.swift` | hearing with NVIDIA's Parakeet: the download, the model, one sentence with it |
| `native/app/TwoEars.swift` | one sentence from two recognisers |
| `native/app/VoiceBar.swift` | the small bar of voice mode, and its switch |
| `native/app/Look.swift` | what the windows are made of: colours, glass, signs and buttons |
| `native/app/Echo.swift`, `Speakers.swift` | tells a voice in the room from what this Mac plays, by comparing how loud both are |
| `native/app/Recording.swift` | which other apps use the microphone right now, such as a call |
| `native/app/Leftovers.swift` | removes what an interrupted start left in the cache folder |
| `native/app/Update.swift` | finding a new version and putting it in place |
| `native/app/Services.swift`, `VoiceSettings.swift` | speech services of your own, and answering aloud |
| `src/bar.js` | connects the app to the engine |
| `src/menus.js` | the menu bar of the app in front: its shortcuts for the model, its commands by name |
| `src/shell.js`, `src/page.js`, `src/files.js`, `src/apps.js`, `src/offers.js` | Terminal commands and what they may do, web pages, files and apps by their names, and what an app can be told by a script |
| `native/livedesk.m` | the helper: watches the screen, reads what is written on it, moves the mouse, types, draws the marks |
| `src/loop.js` | the one loop: a picture goes out, the model's lines come in, each runs as soon as it is complete, and what is new goes out again meanwhile |
| `src/talk.js` | the conversation with the model, and the list of steps a fresh one starts from |
| `src/rules.js`, `src/grammar.js`, `src/line-stream.js` | what the model is told once, and how its lines are read while they arrive |
| `src/acts.js` | carries out one line: clicking, typing, copying, waiting, showing, asking first |
| `src/aim.js` | puts the model's points right |
| `src/desk.js` | talks to the helper |
| `src/field.js` | changes a piece of a long text where it stands, and formatted text |
| `src/part.js` | cuts a part out of what was copied, with its formatting |
| `src/agents.js` | uses the AI tools you already have |
| `src/model.js` | talks to a model with your key |
| `src/safety.js`, `src/answers.js` | which words cannot be taken back, the second look at risky clicks, what counts as a yes |
| `src/tasks.js`, `src/recorder.js`, `src/callouts.js`, `src/own.js` | tasks, their steps for Undo and what to remember, movies, marks on the screen, Glide's own settings |
| `src/mcp.js` | Glide as a tool for Claude |
| `src/host.js`, `src/cli.js` | one run from start to end, and the command line |
