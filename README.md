# Glide

Glide lets an AI model use your Mac. Tell it what you want, out loud or by typing, and its yellow pointer clicks, types and shows you around in your real apps while you watch.

https://github.com/user-attachments/assets/c55aff81-8f23-4b7c-b17f-572c12b7ce2b

The film shows version 0.9. Since 0.10 Glide lives in the notch. Tap the **right Option key** and talk, or hold it, talk and let go. Rest the mouse on the notch and it opens: there you can type, see what you asked before, and change every setting. On a display without a camera it sits in the same place at the top.

Try saying this out loud.

> Open Notes, make a new note called Groceries, and write what I need for pancakes.

Notes opens while you are still talking. Glide starts a part of your sentence as soon as it is sure of it, and a tick under your words says what is done. Say something more halfway ("oh, and add coffee") and it adds that. When it can't know what you mean it asks, and you answer by talking, typing or clicking one of the choices.

Answers appear as a caption in the middle of the screen. Rest the mouse on it to copy it or keep it.

![Listening with a first step done, working, a question, an answer as a caption, the open notch and the page with colours and animals](docs/look.png)

Glide's pointer follows your mouse, flies to where it works and points at things when you ask where they are. It is Glide's own, so you can always tell its moves from yours. The clicks and key presses are real ones. Pick its colour and its shape: an arrow, an orb, a cat, a bird or a fish.

The whole control engine is here: the part that watches the screen, reads the model's commands, moves the mouse and types, and the checks that keep it safe. You bring the AI: the tool you already use, such as Claude Code or Codex, a key for any model, or one running on your own machine with Ollama. Glide has no account and no server of its own.

## Get it

You need a Mac with macOS 13 or later and an AI tool or a key.

**This page describes 0.10.** Its code is here, and the ready-made app follows soon. Until then the download below is 0.9.5, which looks different and lacks some of this. To have 0.10 now, [build it yourself](#build-it-yourself).

**On a Mac with Apple silicon**, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/mzyazuan12/glide/main/install.sh | bash
```

It downloads the newest Glide from [Releases](https://github.com/mzyazuan12/glide/releases), puts it in your Applications folder and opens it. You can also download `Glide.zip` there yourself. Glide is not notarised by Apple, so a copy downloaded in the browser has to be opened the first time with a right-click on Glide.app and Open, or under System Settings › Privacy & Security › Open Anyway.

Everything Glide needs is inside the app, Node included.

When a new version is out, the notch says so and one click updates it. The download is only used if its fingerprint matches and it is signed with the same certificate as the Glide you have.

**Coming from 0.9 or older?** Those versions had no lasting signature, so macOS took every update for a new app and asked for the permissions again. From 0.10 on every version carries the same signature. You allow Glide one last time after this update. Versions before 0.8 can update by running the install command again.

### Build it yourself

On an Intel Mac, or to change something, build it from the source. You need Apple's command line tools (`xcode-select --install`) and [Node](https://nodejs.org) 20 or later.

```bash
git clone https://github.com/mzyazuan12/glide
cd glide
./build.sh
open Glide.app
```

It takes about a minute. `./build.sh release` also makes the `dist/Glide.zip` that is on the Releases page.

A build of your own is signed for your Mac only, so macOS asks for the permissions again after each build. To avoid that, put a code signing certificate of your own in `~/.glide-signing`, or in a folder named by `GLIDE_SIGNING`: the files `sha1`, `password` and `glide.keychain-db`.

## The first time

Glide walks you through it in the notch, one step at a time, and its pointer shows what to press next.

![Four of the five steps: which AI steers it, what macOS has to allow, the shortcut, and a first task](docs/setup.png)

1. **Which AI steers it.** Glide lists the AI tools it found on your Mac: Claude Code, Codex, Grok Build, Cursor and OpenCode. Pick one, or use a key of your own. **Try it** asks the model for the colour of a small drawn square. No picture of your screen is sent for that.
2. **What macOS has to allow.** Screen Recording, so it can see the screen, and Accessibility, so it can click and type. The Microphone only if you want to talk. Each row turns into a tick as soon as it's on.
3. **A try at talking.** Say a sentence. If a word comes out wrong, click it and put it right: Glide remembers.
4. **The shortcut.** Glide looks at which apps you have and marks the keys they already use. Press yours once to see that it works.
5. **A first task.** One click starts it.

## Using it

| | |
|---|---|
| Tap right Option | Glide listens to one request and starts when you pause. Tap again to put it away. |
| Tap right Option twice | Voice mode on or off: no key at all, just talk. |
| Hold right Option | Talk, and let go to send. |
| Rest the mouse on the notch, or click it | It opens. Type, look at earlier tasks, or change a setting. |
| Return | Do it. While it works: change what it is doing. |
| Option+Return | Do this afterwards. |
| Esc | Close. While it works, Esc twice stops it from anywhere. |
| Command+Q in Glide | Closes Glide and turns off the microphone. The shortcut still brings it back. |
| Option+Command+Q in Glide | Quits completely. |

One key is quicker to reach than two or three, and hardly any app uses right Option by itself. The page **Shortcut** has others: right Command, Control+Space, the globe key, or one you record. If another app holds the keys you picked, Glide says so and takes them as soon as they are free. Until Accessibility is on, and while a password field hides the keys from every app, Control+Option+G stands in.

To have Glide ready after a restart, turn on **Open Glide when I log in** on the page About.

The microphone switches itself off after a minute in which nobody says anything, and after your request is done.

**Voice mode** keeps it on. The switch is at the top of the open notch. Say "Open Notes" and Notes opens; nothing has to be pressed, before or after. What people say to each other in the room is neither shown nor sent to a model: Glide acts on a request, a question, or a sentence with its name in it. While another app has the microphone, in a call or when you dictate, only sentences with its name count. "Turn off voice mode" works too. In a quiet room it uses 1.7 % of one processor core (M1 Pro).

When Glide asks before it clicks something like Delete, say "yes" or "no".

## Files, settings and the web

Not everything needs the mouse. Glide can also run Terminal commands, read web pages and find pictures by itself, without opening a window for it.

> Change my wallpaper to a mountain lake.
> How much space is left on this Mac?
> Sort my Downloads folder by kind.
> What's the weather in Tokyo?

The wallpaper needs no model at all: a picture is found and set in about a second. "Another one" gives you the next, and "put my old wallpaper back" does that.

Looking things up, making and sorting files, downloading and changing simple settings happens at once. Glide shows you the command and waits for your yes when it could lose, send or install something, runs a program, or when it can't tell what a command does. Some things it never runs: commands with `sudo`, erasing disks, and reading your saved passwords and keys. Deleted files go to the Trash, and copying or moving never replaces a file that is there. Under **Permissions** you can let it run everything else without asking, or turn commands off.

## Listening

Glide turns your voice into words on your Mac, with the speech recognition that comes with macOS. On macOS 26 and later it uses Apple's dictation model and tells it which names to expect: yours, the apps on your Mac, and names in the window in front of you.

Glide keeps one recogniser ready, so it hears your first word at once. It gets no sound until you ask for it. Each sentence gets its own. Glide usually waits about half a second after you stop talking, a little longer for dictation, or nearly two seconds if the sentence sounds unfinished ("open Safari and…"). If music or a fan keeps playing in the background, Glide listens for a pause in the words. You don't press Return for what you say.

**It learns the words you use.** Put a word right once, and Glide writes it correctly from then on:

- in the notch, before you press Return,
- by saying it: "no, I said Figma",
- or in text Glide typed for you: for a minute after it types, it watches that one text field, and if you change a word it heard, it remembers the new one.

It only learns names and unusual words, never everyday ones, and only when the new word sounds like the old one. A note says what it learned, with an Undo. A word you take out is never learned again by itself. On the page Words you can add names, take them out, and set your own replacements ("when I say my address, write 12 Garden Street"). Everything stays in one file on your Mac, `~/.glide/words.json`.

How often it got a word wrong, on 120 recordings: 40 commands full of app and people's names, each spoken plainly, with a pause in the middle and with room noise, by 8 English voices that come with macOS, with different accents. Played at the speed of speech, on an M1 Pro with macOS 27, 21 December 2026:

| | Words wrong | Names right |
|---|---|---|
| Glide 0.5, its way of listening rebuilt in the same test | 23.2 % | 37 % |
| Glide 0.6, nothing learned yet | 11.1 % | 46 % |
| Glide 0.6, after it has learned the names in the test | 7.1 % | 79 % |

With a pause in the middle of a sentence, 0.5 got 46 % of the words wrong and 0.6 gets 7 %. Recorded voices are clearer than people in a real room, so expect more mistakes than this.

### Another ear, and a voice

This Mac's own recogniser is free and offline, and Glide is quiet. The page Voice changes both:

| | Services |
|---|---|
| Writes down what you say | OpenRouter, Grok (xAI API), Mistral, Deepgram, OpenAI, ElevenLabs, Groq, AssemblyAI or a compatible endpoint |
| Answers aloud when you talk to it | This Mac, OpenRouter, Grok (xAI API), Groq, Azure Speech, ElevenLabs, Cartesia, Deepgram, Fish Audio or a compatible endpoint |

Voice keys are stored separately from the keys used for desktop control. Choosing a remote transcriber sends your sentence audio and, where supported, vocabulary hints. Choosing a remote voice sends the reply text. OpenRouter defaults to `openai/whisper-1` for transcription and `elevenlabs/eleven-v3` with `george` for speech. You can change the model and voice. Pick MP3 or raw 24 kHz mono PCM according to the model's supported output. MP3 plays once it has downloaded. PCM streams as it arrives.

You can save a speech key or use it just for this session. "Try it" says at once whether it works and how long it took. You still see your words while you talk; the service gets each finished sentence once. When it has no answer after three seconds, Glide goes on with this Mac's own words. While Glide talks it doesn't listen, and the shortcut makes it quiet.

## Pointing

Ask "where do I turn off notifications?" and the pointer flies there, a yellow outline closes around the right control and a note beside it explains. Several things at once are numbered. The marks stay until you click, scroll, or the screen changes.

The model reads your screen from a smaller picture, so the point it names can be a little off, especially on small text. Glide puts it right before anything is drawn or clicked: it moves the point onto the control macOS knows is there, or onto the words the model said it meant, which Glide reads off the screen itself. That works in apps that tell macOS nothing about their buttons, too.

On 7 screens (5 made-up pages and Calculator and Font Book) with 123 buttons, menus, list rows and icons, Claude Haiku 5.5 named a point on the right thing 96.7 % of the time. After Glide put it right: 99.2 %, and 9 of 10 points then sat within about a point of the middle of the thing.

## Connect your apps

On the page **Connections** Glide can work with Gmail, Google Calendar, GitHub, Slack, Notion and many other apps directly, without clicking through them. This goes through [Composio](https://composio.dev): you make a free account there and paste its key, and you sign in to each app in your browser. When you open one of these sites, such as Gmail, Glide can offer to connect it. Choose **Never for this app** and it won't ask again.

Reading happens by itself. Anything that sends, changes or deletes asks you first. This part is new and has been tested against a stand-in for Composio, not yet with many real accounts. Please open an issue if something is off.

## The AI it uses

Rest the mouse on the notch and open the page **AI**.

| Use | Model at first | Tried |
|---|---|---|
| Claude Code | haiku | yes, first command after about 1 s |
| Codex, also the one inside the ChatGPT app | gpt-6.1-terra | yes, first command after about 3 s |
| Grok Build, also Cursor's older `cursor-agent`, and OpenCode | whatever is set there | not yet with real tasks. Please open an issue if something is off |

**Thinking** sets how long it thinks before each step: quick, balanced or careful.

Glide starts the installed tool. Usage and charges depend on your account and model. [Grok Build](https://grok.com/docs) requires a signed-in `grok` CLI that supports images over ACP. Check `/usage` there. The Grok API entry uses a separate xAI key. Choosing Grok Build does not transfer plan credits to API requests. The tool only answers: its own abilities, like running commands or changing files, are switched off, and Glide closes it if it tries.

**With an API key**, choose **A key of my own**, select a provider, and enter a model that can read pictures. The key is kept in a file only your Mac account can open, `~/Library/Application Support/Glide/keys.json`. Older versions kept it in the login keychain, which asked for your password after every update. Glide asks for that old key once and moves it. **Use for session** keeps a key in memory only. Which models you can use, their rules and their price depend on the provider.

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
| A permission is on in System Settings, but Glide shows it off | Switch it off and on once there. This happens after moving from 0.9 or older, and only once. |
| The pointer moves but nothing is clicked | Accessibility is off. Open the page Permissions. |
| The shortcut does nothing | The page Shortcut shows whether another app holds it, and lights up when it arrives. |
| It says a tool isn't signed in | Open that tool once, sign in, and try again. |
| It hears nothing | Check which microphone is chosen under System Settings › Sound. |
| It writes down what a video says | The microphone hears your speakers. Use headphones, or type. |
| It keeps getting a name wrong | Put it right once, or add it on the page Words. |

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
- **It waits for your apps.** After closing a tab or sending something, Glide waits until the app has reacted before the model goes on, so the model doesn't do it twice because it saw an old picture. If the model still sends the very same command and nothing on the screen has changed, that one is left out once. The task goes on, and asked again it runs.
- **It checks before risky clicks.** On a button like Send, Pay, Delete or Publish it shows a countdown. Tab means go now, Esc means don't. If the click isn't something you asked for, it asks and waits for your answer.
- **You can change your mind.** Say it or type it while it works ("use the blue one instead"). In the terminal, start the line with `+` to add another task for afterwards.
- **It asks when it can't know.** Two people called Sam? It waits for your answer before it goes on.
- Don't use it for passwords or card numbers. It is told never to type them.

The countdown relies on the labels apps give their buttons. Some apps, mostly games and drawing apps, have none.

## Speed

**Everyday work needs no model.** Opening and closing apps, sites and folders, tabs, searches, a new note, volume, media keys, screenshots and buttons you name are done by Glide itself, on your Mac, whichever model you picked. They start while you are still talking: opening something as soon as its name is clear, everything else once you have said something after it. In a recorded sentence of 3.4 seconds, "Open Notes, and then open Mail, and mute the sound", the command to open Notes went out 1.2 seconds after the shortcut was pressed. Only the parts that need thought go to the model. A web address it doesn't know is never opened from speech alone, because those are easily misheard.

**One answer per task where possible.** The model writes all steps and says it is done in the same reply. Glide checks on your Mac that the screen changed, in place of asking the model to look again. Six jobs in a made-up notes and browser app, the same for both versions, one run each, 23 December 2026:

| | Glide 0.9.5 | Glide 0.10 |
|---|---|---|
| Claude Haiku 5.5 | 24.8 s, 5 of 6 right | 16.5 s, 6 of 6 right |
| Claude Haiku 5.5, in an app that reacts slowly | 43.3 s, 3 of 6 right | 24.7 s, 6 of 6 right |
| GPT-6.1 Terra through Codex, already started | 27.4 s, 6 of 6 right | 14.9 s, 6 of 6 right |

For standalone questions like “What is photosynthesis?” the Mac app sends a short text request without a screenshot, and the caption fills as the words arrive.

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

Prices and limits are from [OpenAI's announcement](https://openai.com/index/meet-skydive/) and [pricing page](https://chatgpt.com/pricing) on 21 December 2026. Skydive also comes with ChatGPT Business Premium, and Plus subscribers can try it for 60 minutes a week until 2 January 2027. We haven't measured the two against each other. Skydive's model was trained for this job and yours probably wasn't, so Skydive may well be faster or more accurate on hard screens.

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

Pictures of your screen go to the AI you picked and nowhere else, and only while Glide works. Glide doesn't keep them. Tasks and the things you asked it to remember stay in `~/.glide/tasks.json`. What a Terminal command prints and the words of a page Glide reads go to the AI you picked too. Looking for a picture sends the words you look for to wallhaven.cc, Wikimedia Commons or Openverse. If you connect an app, what Glide reads or does there goes through Composio. The ready-made app asks GitHub for the newest version when it opens and every six hours, and sends nothing about you with that. Movies are only made with `--record`.

## The code

| File | What it does |
|---|---|
| `native/app/Companion.swift`, `Notch.swift`, `NotchView.swift` | the notch and what it shows when |
| `native/app/Panel.swift`, `Pages.swift`, `Setup.swift`, `Parts.swift` | the pages inside it and the first-time setup |
| `native/app/Pointer.swift`, `Shapes.swift`, `Motion.swift` | the pointer that follows you, and its shapes |
| `native/app/Shortcut.swift`, `Keys.swift` | the shortcut, and which keys other apps use |
| `native/app/Ears.swift`, `Words.swift`, `Learning.swift` | listening, the words it knows, learning from your corrections |
| `native/app/Update.swift` | finding a new version and putting it in place |
| `native/app/Services.swift`, `VoiceSettings.swift` | speech services of your own, and answering aloud |
| `src/bar.js` | connects the app to the engine |
| `src/reflex.js`, `src/hands.js` | what needs no model: reads it in your words, and does it while you talk |
| `src/shell.js`, `src/page.js`, `src/pictures.js` | Terminal commands and what they may do, web pages, pictures and the wallpaper |
| `src/connect.js` | connected apps, through Composio |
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
