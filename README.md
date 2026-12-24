# Glide

Glide lets an AI model use your Mac. Tell it what you want, out loud or by typing, and its yellow pointer clicks, types and shows you around in your real apps while you watch.

https://github.com/user-attachments/assets/c55aff81-8f23-4b7c-b17f-572c12b7ce2b

The yellow Glide pointer rests beside the camera at the top of your screen. Click it to type, or press your shortcut, such as Option+Space, to speak. The gear opens **Settings**. Drag the pointer out to let it float. Drag it onto the camera or click the empty ring to dock it again. On displays without a camera cutout, the controls sit just below the menu bar.

Try saying this out loud.

> File the invoices in Taxes 2026, then tell Sam.

Glide shows your words as you speak. Say "Open Notes and write a shopping list" and Glide can open Notes while you finish the sentence. A direct request like "Click Settings" can also start immediately. Glide checks for a single matching navigation control and verifies the target again under the pointer. These actions work locally with any selected model. An early action can happen before you correct yourself. Typing, closing tabs, sending and other consequential actions wait for your final words.

Answers open near the center of your screen. Scroll to read, copy the text or close the panel. Short progress updates stay beside the task field. A new request dismisses the previous answer.

Say something more halfway ("oh, and tell him they're early") and it adds that. When it can't know what you mean, it asks in the bubble, and you answer by talking, typing or clicking one of the choices. Ask it to show you where something is, and it points there and explains.

![The pointer with its bubble: waiting for a task, working, asking which folder is meant, done, and a word it learned](docs/look.png)

The yellow pointer is Glide's own, so you can always tell its moves from yours. The clicks and key presses are real ones.

The whole control engine is here: the part that watches the screen, reads the model's commands, moves the mouse and types, and the checks that keep it safe. You bring the AI: the tool you already use, such as Claude Code or Codex, a key for any model, or one running on your own machine with Ollama. Glide has no account and no server of its own.

## Get it

You need a Mac with macOS 13 or later and an AI tool or a key.

**On a Mac with Apple silicon**, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/mzyazuan12/glide/main/install.sh | bash
```

It downloads the newest Glide from [Releases](https://github.com/mzyazuan12/glide/releases), puts it in your Applications folder and opens it. You can also download `Glide.zip` there yourself. Glide is not notarised by Apple, so a copy downloaded in the browser has to be opened the first time with a right-click on Glide.app and Open, or under System Settings › Privacy & Security › Open Anyway.

Everything Glide needs is inside the app, Node included.

Right-click the notch or the floating pointer to check for updates. Starting with 0.9.3, Glide keeps your shortcut and never resets your privacy permissions during an update. macOS can still ask again if it treats the new build as a different app. The public ZIP uses ad hoc signing. Versions before 0.8 can update by running the install command again.

### Build it yourself

On an Intel Mac, or to change something, build it from the source. You need Apple's command line tools (`xcode-select --install`) and [Node](https://nodejs.org) 20 or later.

```bash
git clone https://github.com/mzyazuan12/glide
cd glide
./build.sh
open Glide.app
```

It takes about a minute. `./build.sh release` also makes the `dist/Glide.zip` that is on the Releases page.

To use a consistent signing identity for the app and its helpers, set `GLIDE_SIGN_IDENTITY` to your code signing identity before building. The default is ad hoc signing. For public distribution, use a Developer ID Application identity and follow [Apple’s distribution guidance](https://developer.apple.com/macos/distribution/).

## The first time

Glide walks you through it, one step at a time, and its pointer shows what to press next.

![The first-time setup: which AI steers it, what macOS has to allow, and a first try at talking](docs/setup.png)

1. **Which AI steers it.** Glide lists the AI tools it found on your Mac: Claude Code, Codex, Grok Build, Cursor and OpenCode. Pick one or choose a provider. **Try it** asks the model to identify the color of a generated square. It sends no desktop screenshot for this check. Provider charges may apply.
2. **What macOS has to allow.** Screen Recording, so it can see the screen, and Accessibility, so it can click and type. The Microphone only if you want to talk. Each row turns into a tick as soon as it's on, no restart needed.
3. **A try at talking.** Say a sentence. If a word comes out wrong, click it and put it right: Glide remembers. Add the names you often say.
4. **The shortcut and notch.** Press your shortcut once to check that it works. Pick a different one if another app already uses it. Choose whether to dock Glide at the top of the display.
5. **First task.** Click any example once to start immediately, or choose **Write my own**.

You can repeat setup from Settings → General.

## Using it

| | |
|---|---|
| Click the yellow pointer in the notch | Open the editor. Click the microphone to speak, or type and click the send arrow. |
| Command+, in Glide | Open Settings. |
| Your setup shortcut | Glide opens and listens. Press again to put it away or stop listening during a task. |
| Command+Q in Glide | Stops the task, turns off the microphone and closes Glide’s windows. The app stays in the background to handle your shortcut. |
| Option+Command+Q in Glide | Quits completely and releases the shortcut. Open Glide from Applications to enable it again. |
| Click the yellow pointer | write what you want instead |
| Return | do it. While it works: change what it is doing |
| Option+Return | do this afterwards |
| Esc | stop. While it works, Esc twice stops it from anywhere |
| Drag the pointer | it rests wherever you leave it. Near a corner, or the middle of the top or bottom edge, it snaps there |
| Right-click the pointer | settings, your words, where it rests, quit |

If you chose **Option+Space**, you can press it after **Quit Glide (Keep Option+Space)**. The listener lasts until you quit completely or log out. To make the shortcut available after restarting your Mac, turn on **Opens when I log in** in Settings.

The microphone switches itself off after a minute in which nobody says anything. In Settings you can keep it on, have the pointer open where it rests instead of at your mouse, or hide it while there is nothing to do.

The engine starts when the microphone opens or you start typing. It shuts down after a minute of inactivity. Your AI tool uses additional memory while it works.

## Listening

Glide turns your voice into words on your Mac, with the speech recognition that comes with macOS. On macOS 26 and later it uses Apple's dictation model and tells it which names to expect: yours, the apps on your Mac, and names in the window in front of you.

Each sentence gets its own recogniser. Glide usually waits about half a second after you stop talking, a little longer for dictation, or nearly two seconds if the sentence sounds unfinished ("open Safari and…"). If music or a fan keeps playing in the background, Glide listens for a pause in the words. You don't press Return for what you say.

**It learns the words you use.** Put a word right once, and Glide writes it correctly from then on:

- in the bubble, before you press Return,
- by saying it: "no, I said Figma",
- or in text Glide typed for you: for a minute after it types, it watches that one text field, and if you change a word it heard, it remembers the new one.

It only learns names and unusual words, never everyday ones, and only when the new word sounds like the old one. A note in the bubble says what it learned, with an Undo. A word you take out is never learned again by itself. Under Settings › Your words you can add names, take them out, and set your own replacements ("when I say my address, write 12 Garden Street"). Everything stays in one file on your Mac, `~/.glide/words.json`.

How often it got a word wrong, on 120 recordings: 40 commands full of app and people's names, each spoken plainly, with a pause in the middle and with room noise, by 8 English voices that come with macOS, with different accents. Played at the speed of speech, on an M1 Pro with macOS 27, 21 December 2026:

| | Words wrong | Names right |
|---|---|---|
| Glide 0.5, its way of listening rebuilt in the same test | 23.2 % | 37 % |
| Glide 0.6, nothing learned yet | 11.1 % | 46 % |
| Glide 0.6, after it has learned the names in the test | 7.1 % | 79 % |

With a pause in the middle of a sentence, 0.5 got 46 % of the words wrong and 0.6 gets 7 %. Recorded voices are clearer than people in a real room, so expect more mistakes than this.

### Another ear, and a voice

This Mac's own recogniser is free and offline, and Glide is quiet. Settings › Voice changes both:

| | Services |
|---|---|
| Writes down what you say | OpenRouter, Grok (xAI API), Mistral, Deepgram, OpenAI, ElevenLabs, Groq, AssemblyAI or a compatible endpoint |
| Answers aloud when you talk to it | This Mac, OpenRouter, Grok (xAI API), Groq, Azure Speech, ElevenLabs, Cartesia, Deepgram, Fish Audio or a compatible endpoint |

Voice keys are stored separately from the keys used for desktop control. Choosing a remote transcriber sends your sentence audio and, where supported, vocabulary hints. Choosing a remote voice sends the reply text. OpenRouter defaults to `openai/whisper-1` for transcription and `elevenlabs/eleven-v3` with `george` for speech. You can change the model and voice. Pick MP3 or raw 24 kHz mono PCM according to the model's supported output. MP3 plays once it has downloaded. PCM streams as it arrives.

You can save a speech key in Keychain or use it just for this session. "Try it" says at once whether it works and how long it took. You still see your words while you talk; the service gets each finished sentence once. When it has no answer after three seconds, Glide goes on with this Mac's own words. While Glide talks it doesn't listen, and the shortcut makes it quiet.

## Pointing

Ask "where do I turn off notifications?" and the pointer flies there, a yellow outline closes around the right control and a note beside it explains. Several things at once are numbered. The marks stay until you click, scroll, or the screen changes.

The model reads your screen from a smaller picture, so the point it names can be a little off, especially on small text. Glide puts it right before anything is drawn or clicked: it moves the point onto the control macOS knows is there, or onto the words the model said it meant, which Glide reads off the screen itself. That works in apps that tell macOS nothing about their buttons, too.

On 7 screens (5 made-up pages and Calculator and Font Book) with 123 buttons, menus, list rows and icons, Claude Haiku 5.5 named a point on the right thing 96.7 % of the time. After Glide put it right: 99.2 %, and 9 of 10 points then sat within about a point of the middle of the thing.

## The AI it uses

Click the gear in the notch, or right-click the floating pointer.

| Use | Model at first | Tried |
|---|---|---|
| Claude Code | haiku | yes, first command after about 1 s |
| Codex, also the one inside the ChatGPT app | gpt-6.1-terra | yes, first command after about 3 s |
| Grok Build, also Cursor's older `cursor-agent`, and OpenCode | whatever is set there | not yet with real tasks. Please open an issue if something is off |

**Thinking** sets how long it thinks before each step: quick, balanced or careful.

Glide starts the installed tool. Usage and charges depend on your account and model. [Grok Build](https://grok.com/docs) requires a signed-in `grok` CLI that supports images over ACP. Check `/usage` there. The Grok API entry uses a separate xAI key. Choosing Grok Build does not transfer plan credits to API requests. The tool only answers: its own abilities, like running commands or changing files, are switched off, and Glide closes it if it tries.

**With an API key**, choose **A key of my own**, select a provider, and enter its exact vision model ID. Automatic Keychain checks run silently. **Try it** can request access to a locked key. If macOS keeps prompting, cancel the dialog, paste the API key in the provider field and choose **Use for session**. The key stays in memory until you quit Glide completely with ⌥⌘Q. This leaves your saved key unchanged. Use **Settings → Voice** for a speech key. Model availability, access, content policies and fees vary by provider.

The app and CLI use the same [provider catalog](src/providers.json). It lists the endpoint and CLI key variable for each provider. Hosted providers include Anthropic, OpenAI, OpenRouter, DeepSeek, Google Gemini, xAI, Groq, Mistral, Together AI, Fireworks AI, NVIDIA NIM, Vercel AI Gateway, Hugging Face, Z.ai, Alibaba Cloud International and SiliconFlow. You can also choose Ollama, LM Studio, or **Custom** for an OpenAI-compatible server. For Custom, enter the full chat completions URL, including the path. Use HTTPS or a local loopback address. Only choose services you trust with the screenshots required to perform the task.

CLI examples follow.

| Model from | Write |
|---|---|
| [Anthropic](https://platform.claude.com) | `anthropic:claude-haiku-5-5` |
| [OpenRouter](https://openrouter.ai/keys) | `openrouter:anthropic/claude-haiku-5.5` |
| [DeepSeek](https://platform.deepseek.com) | `deepseek:deepseek-flash` |
| [OpenAI](https://platform.openai.com) | `openai:` and a model that reads images |
| [Ollama](https://ollama.com) | `ollama:` and a model that reads images. No key needed |

## If something goes wrong

| You see | Do this |
|---|---|
| A permission is on in System Settings, but Glide shows it off | In Glide Settings, open Permissions and check again. If needed, quit completely and reopen the copy in Applications. Check the affected permission in System Settings. |
| The pointer moves but nothing is clicked | Accessibility is off. Right-click the pointer › Settings › Permissions. |
| It says a tool isn't signed in | Open that tool once, sign in, and try again. |
| It hears nothing | Check which microphone is chosen under System Settings › Sound. |
| It writes down what a video says | The microphone hears your speakers. Use headphones, or type. |
| It keeps getting a name wrong | Put it right once in the bubble, or add it under Your words. |

## From the terminal

The same engine works without the app.

```bash
npm link
glide "open Notes and write a shopping list for pancakes" --model claude-code:haiku
```

`npm link` gives you the `glide` command. If it says permission denied, use `node src/cli.js` in place of `glide`. `codex:gpt-6.1-terra`, `grok:default` and `opencode:default` work the same way. With a key, use for example `anthropic:claude-haiku-5-5` and put the key in `ANTHROPIC_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY` or `OPENAI_API_KEY`. Put your choice in `GLIDE_MODEL` to skip `--model`.

Started this way, macOS counts it as your terminal app, so that is the one that needs Screen Recording and Accessibility.

## Inside Claude

The other way round works too: Claude can use Glide as a tool. Then the Claude you are chatting with steers the pointer, and you don't need a model key for it.

For [Claude Code](https://claude.com/claude-code), after `./build.sh`:

```bash
claude mcp add glide -- node "$PWD/src/cli.js" mcp
```

Open a new chat in the same folder and say what you want:

> Use Glide to open Notes and write a shopping list for pancakes.

Add `--scope user` after `add` to have it in every folder. macOS counts Glide as the app the chat runs in, so that is the one that needs Screen Recording and Accessibility.

You choose the model and how long it thinks in Claude itself. Less thinking makes it quicker, more makes it surer on tricky screens. It is slower than the app in any case, because each step arrives whole instead of word by word.

If Claude asks before each step, choose to always allow Glide. Your clicks count as you taking over the Mac. Esc twice stops it here too, and buttons like Send or Delete wait for your yes unless you asked for them.

The pictures of your screen become part of the chat: they go to Claude, and Claude Code keeps them on your Mac with the rest of that chat.

## Games

An AI model needs most of a second for one answer. In a game where trains rush at you, that is too late. So Glide has a game player of its own for one kind of game: you run or ride away from the camera on three lanes, jump, roll and change lanes, as in Subway Surfers. Ask "play this and get as far as you can" and the model starts the game, then hands over.

The player looks at up to 60 pictures a second with a small network that runs on your Mac, on the Neural Engine, and presses the arrow keys itself. The model is only asked again when something is in the way, so a long game costs almost nothing. After a crash it starts the next run. Press any key or click to take over.

One try each in the browser version of Subway Surfers, both starting with the game's tutorial, with Claude Haiku 5.5, 22 December 2026: version 0.6 scored 44 and never got past the first barrier. Version 0.7 ran for 64 seconds and scored 815. It still crashes, mostly into trains it sees late.

It does not know other kinds of games. There the model plays by itself, which is fine for chess and too slow for most games with a clock.

The player is a separate program that starts with the game and ends with it. It takes about 30 MB while it plays and nothing the rest of the time.

## Staying in control

- **Your mouse and keyboard come first.** Click or scroll and Glide stops what it was doing, waits until you are finished, looks again and carries on.
- **Press Esc twice to stop it**, or say "stop".
- Glide allows repeated actions, including closing tabs. If a model repeats a command by mistake, it can affect more than one tab or document.
- **It checks before risky clicks.** On a button like Send, Pay, Delete or Publish it shows a countdown. Tab means go now, Esc means don't. If the click isn't something you asked for, it asks and waits for your answer.
- **You can change your mind.** Say it or type it while it works ("use the blue one instead"). In the terminal, start the line with `+` to add another task for afterwards.
- **It asks when it can't know.** Two people called Sam? It waits for your answer before it goes on.
- Don't use it for passwords or card numbers. It is told never to type them.

The countdown relies on the labels apps give their buttons. Some apps, mostly games and drawing apps, have none.

## Speed

For standalone questions like “What is photosynthesis?”, the Mac app sends a short text request without a screenshot. The answer window updates as words arrive. If you asked out loud and enabled speech, Glide can start speaking the first sentence early. A remote voice can receive two requests, one for that sentence and another for the rest. Simple whole-number calculations can run locally.

The Mac app sends a clear request like "Open Notes" or "Launch Chrome" straight to macOS when it recognises the [app name](src/launch.js). A simple launch needs no model reply. Because speech recognition can revise an early guess, an app may already have opened by the time you correct its name.

Most tools like this take a screenshot, wait for the model, do one action, then take another screenshot. Glide sends the newest picture of the screen, and the model answers with short lines such as `click 412,233`. Each line runs as soon as it is written, while the model is still writing the next one.

For tasks that need a model, speed depends mostly on how quickly it starts answering. These measurements used the same screen for six tries per model on 17 December 2026.

| Model | First command after | Clicks on target |
|---|---|---|
| Claude Haiku 5.5 | 0.64 s | 6 of 6 |
| Claude Haiku 5.5 through OpenRouter | 0.80 s | 6 of 6 |
| DeepSeek Flash | 1.26 s | 6 of 6 |
| Gemini 3.1 Flash Lite | 1.35 s | 0 of 6 |

<details>
<summary>The test page, in real time</summary>

![A test page being cleared: eight red targets, a form, a drag and a long scroll](docs/demo.gif)

This page exists only to measure speed: eight targets that appear one after another, a form, a drag and a long scroll. The recording is the best run, made with version 0.1 and Claude Haiku 5.5: 22 actions in 14.7 seconds, none failed. It shows the pointer Glide had back then.
</details>

## Glide and Skydive

Skydive is OpenAI's live computer use in ChatGPT. Glide is an independent, open source take on the same idea, written from scratch from what OpenAI has described and how the app behaves. It contains no OpenAI code and is not affiliated with or endorsed by OpenAI.

| | Skydive | Glide |
|---|---|---|
| Price | Part of ChatGPT Pro, from $100 a month | Free. It uses the AI plan or key you have |
| Time | 5 hours a week on the $100 plan | No limit of its own |
| Model | OpenAI's | Yours to choose |
| Source code | Not published | Here, MIT licence |
| Runs on | Mac and Windows | Mac |
| Talking to it while it works | Yes | Yes |

Prices and limits are from [OpenAI's announcement](https://openai.com/index/meet-skydive/) and [pricing page](https://chatgpt.com/pricing) on 21 December 2026. Skydive also comes with ChatGPT Business Premium, and Plus subscribers can try it for 60 minutes a week until 2 January 2027. We haven't measured the two against each other. Skydive's model was trained for this job and yours probably wasn't, so expect Skydive to be faster and more accurate.

## Options

```
glide "TASK" --model PROVIDER:MODEL

  --effort low         how long an AI tool thinks: low, medium or high
  --seconds 180        stop after this long
  --fps 12             pictures a second; use 20 or more for anything that moves
  --pointer balanced   fast, balanced or deliberate
  --on-user pause      pause when you touch the Mac, or stop
  --instructions TEXT  something to follow every time, or @file.txt
  --save-folder DIR    where new files should go
  --record             save a movie of the run and a log (needs macOS 15)
  --hear COMMAND       let it hear what the Mac plays, through your own speech-to-text command
  --no-cursor          hide the yellow pointer
  --no-check           skip the second look at risky clicks
  --base-url URL       any server that speaks OpenAI's chat format, with --model custom:NAME
  --json               print the result as JSON

glide --continue       go on with the last paused task
glide tasks            list earlier tasks
glide memory           what it was asked to remember
```

`glide --help` lists the rest.

<details>
<summary>The lines the model writes</summary>

Coordinates are pixels in the newest picture.

```
move X,Y [SPEED]     move +DX,-DY     nudge DX,DY      click [X,Y] [right|middle] [x2]
double X,Y           down / up        drag X1,Y1 X2,Y2 [MS]
scroll DY [at X,Y]   scroll DX,DY     key cmd+t        hold KEY [MS]    let KEY    release
text LITERAL         paste LITERAL    open APP         system NAME      angle DEG
sleep MS             wait until T     confirm MS X,Y LABEL       peek N
read [WORDS]         inspect [X1,Y1 X2,Y2]             motion on|off
point X,Y ["WORDS"] [COLOR] : TEXT    label X,Y [COLOR] : TEXT    click X,Y "WORDS"
arrow X1,Y1 X2,Y2    circle X,Y R    rect X1,Y1 X2,Y2    arc, polyline, pen, platter    erase [ID]
stroke X,Y X,Y ... [curve]      hold KEY+KEY [MS]     window left|right|full|...
task add|start|pause|drop|done|title|list        remember TEXT    forget N    recall WORDS
play      play off
look      note TEXT      say TEXT      ask QUESTION | CHOICE | CHOICE      done TEXT      fail TEXT
```

If a line fails, the rest of that reply is skipped, held keys are released, and the model hears about it with the next picture.
</details>

## Privacy

What you say is turned into words on your Mac. The sound never leaves it, unless you pick a speech service: then that company gets each sentence you say, and the words you added under Your words. The words go to your model with the task. The names Glide learned stay in `~/.glide/words.json` and are not sent anywhere: they only help the recogniser on your Mac.

Pictures of your screen go to the AI you picked and nowhere else, and only while Glide works. Glide doesn't keep them. Tasks and the things you asked it to remember stay in `~/.glide/tasks.json`. The ready-made app asks GitHub for the newest version when it opens and every six hours, and sends nothing about you with that. Movies are only made with `--record`.

## The code

| File | What it does |
|---|---|
| `native/app/Companion.swift` | the pointer and its bubble |
| `native/app/Ears.swift`, `Words.swift`, `Learning.swift` | listening, the words it knows, learning from your corrections |
| `native/app/Update.swift` | finding a new version and putting it in place |
| `native/app/Services.swift`, `VoiceSettings.swift` | speech services of your own, and answering aloud |
| `native/app/Setup.swift`, `SettingsWindow.swift`, `Parts.swift` | the first-time setup and the settings |
| `src/bar.js` | connects the app to the engine |
| `native/livedesk.m` | the helper: watches the screen, reads what is written on it, moves the mouse, types, draws the marks |
| `src/loop.js` | the main loop |
| `src/aim.js` | puts the model's points right |
| `src/grammar.js`, `src/line-stream.js` | reads the model's lines as they arrive |
| `src/desk.js` | talks to the helper |
| `src/player.js`, `src/runner.js`, `native/player.m` | the game player: its thread, how it decides, its eyes and keys |
| `native/runner-sight.mlmodelc` | the small network the game player sees with |
| `src/agents.js` | uses the AI tools you already have |
| `src/model.js` | talks to a model with your key |
| `src/safety.js` | the second look at risky clicks |
| `src/tasks.js`, `src/recorder.js`, `src/hearing.js`, `src/callouts.js` | tasks and memory, movies, sound, marks on screen |
| `src/mcp.js` | Glide as a tool for Claude |
| `src/host.js`, `src/cli.js` | one run from start to end, and the command line |

`npm test` runs the tests. They use a pretend screen, so your mouse stays still. The Mac tests compile the session, speech, provider and layout checks with Swift. The model and speech checks use generated data and mock responses. They require no live API accounts.

## Licence

MIT
