# Using Glide

Everything Glide can do and every setting. The short version is on the [front page](../README.md).

## Contents

- [The first time](#the-first-time)
- [Keys and listening](#keys-and-listening)
- [Voice mode](#voice-mode)
- [While it works](#while-it-works)
- [Undo](#undo)
- [Files, settings and the web](#files-settings-and-the-web)
- [Keys and menus by name](#keys-and-menus-by-name)
- [It remembers what you just said](#it-remembers-what-you-just-said)
- [Telling Glide about Glide](#telling-glide-about-glide)
- [How it hears you](#how-it-hears-you)
- [Its look](#its-look)
- [Pointing](#pointing)
- [The AI it uses](#the-ai-it-uses)
- [Staying in control](#staying-in-control)
- [From the terminal](#from-the-terminal)
- [Options in the terminal](#options-in-the-terminal)
- [Inside Claude](#inside-claude)
- [If something goes wrong](#if-something-goes-wrong)

## The first time

Glide walks you through it in the notch, one step at a time, and its pointer shows what to press next.

![Four of the five steps: which AI steers it, what macOS has to allow, a try at talking, and a first task](setup.png)

1. **Which AI steers it.** Glide lists the AI tools it found on your Mac: Claude Code, Codex, Grok Build, Cursor and OpenCode. Pick one, or use a key of your own. **Try it** asks the model for the colour of a small drawn square. No picture of your screen is sent for that.
2. **What macOS has to allow.** Screen Recording, so it can see the screen, and Accessibility, so it can click and type. The Microphone only if you want to talk. Full Disk Access only if Glide should find, open and move files everywhere on your Mac, without macOS asking for each folder. The last two can wait. Each row turns into a tick as soon as it's on.
3. **A try at talking.** Say a sentence. If a word comes out wrong, click it and put it right: Glide remembers.
4. **The shortcut.** Glide looks at which apps you have and marks the keys they already use. Press yours once to see that it works.
5. **A first task.** One click starts it.

## Keys and listening

| | |
|---|---|
| Tap right Option | Glide listens, and goes on listening until you switch it off: [voice mode](#voice-mode). While it listens, a tap means that your next words are for Glide. |
| Tap right Option twice | Voice mode off. |
| Hold right Option | Talk for as long as you like. Glide works while you speak, and in each pause it does all you have said so far. Letting go only says that this was all. The microphone opens the moment the key goes down, so you can start at once. |
| Rest the mouse on the notch, or click it | It opens. Type, look at earlier tasks, or change a setting. |
| Return | Do it. While it works: change what it is doing. |
| Option+Return | Do this afterwards. |
| Esc | Close. While it works, Esc twice stops it from anywhere. |
| Command+Q in Glide | Closes Glide and turns off the microphone. The shortcut still brings it back. |
| Option+Command+Q in Glide | Quits completely. |

One key is quicker to reach than two or three, and hardly any app uses right Option by itself. The page **Shortcut** has others: right Command, Control+Space, the globe key, or one you record. If another app holds the keys you picked, Glide says so and takes them as soon as they are free. Until Accessibility is on, and while a password field hides the keys from every app, Control+Option+G stands in.

To have Glide ready after a restart, turn on **Open Glide when I log in** on the page About.

If you want the microphone off again after each request, choose **Stop** at **After a request** in the notch. Then a tap is for one request, a tap twice switches voice mode on or off, and the microphone also switches itself off after a minute in which nobody says anything.

When Glide asks before it clicks something like Delete, press Tab, or say "yes" or "no".

## Voice mode

In voice mode the microphone stays open and there is no key to press: just talk. Tap your shortcut once, or turn it on in the notch, under **Listen**. It stays on after a task, and also when you open Glide again.

A small bar of glass appears. It shows your words while you say them, in one line what Glide is doing and, when a task is done, **Undo**. Drag it wherever you like, and it stays there. The notch keeps everything else and rests as usual. If Glide has a question, the notch opens with the answers.

**It works while you talk.** What is certain is done at once, and what your next words may still change waits: the note opens while you say what goes into it, but nothing is searched for with half a phrase. After your last word it waits only as long as it needs to know that you have finished. What comes then is usually decided already.

**It leaves other talk alone.** The model decides from the words whether something was meant for it. A sentence for somebody in the room is left without a reply. It gets this wrong now and then, mostly with sentences that could be either, such as "remind your sister that we leave at eight". Say "stop" if it starts on something you didn't mean.

**Films and music.** Glide compares how loud your Mac plays with what the microphone hears, so a voice from your speakers is not taken for yours. You can talk over it.

**Its own voice.** If Glide answers aloud, you can talk over it, and it falls silent. The first time it has to find out how loud its voice arrives at the microphone, which takes about a second or two. With this Mac's own voice it cannot do that and hears you when it has finished.

**Calls.** While another app uses the microphone, such as a call or an app you dictate to, Glide takes nothing. This needs macOS 14.2 or later. On an older Mac, turn voice mode off before a call.

**To turn it off**, use the switch in the bar, the notch, or tap the shortcut twice.

In voice mode every sentence it understands goes to the AI you picked, with a picture of your screen, because something has to decide whether you meant Glide. That includes what other people in the room say. The sound itself stays on your Mac, unless you chose a speech service. Each sentence also counts towards your AI plan or key.

## While it works

**It starts while you talk.** "Open YouTube, and then go to neural networks": YouTube is open before you have finished. Glide does each part of a sentence once, as soon as nothing you may still say can change it. A search goes out when the word after it shows that it is complete: "search for salt and" waits, "search for salt and open" does not. While you speak, each answer of the model also says what would be left if you stopped there, so the end of your sentence needs no question of its own. Sending, paying, deleting and Terminal commands that change something wait until you have finished. When the recogniser takes a word back, what Glide had planned for that word is dropped.

**Nothing in it, nothing happens.** A cough, a stray word or gibberish ends without a word, and Glide goes on listening. The model decides that, so a small one gets it wrong now and then.

**Change your mind.** Say or type it at any time: "use the blue one instead", "and write Lamp above it". Option+Return keeps something for afterwards.

**Ask.** "How far are you?", "how many emails were in there?": the answer appears while the work goes on. A question never stops a task. "Stop" does, and so does pressing Esc twice.

**Long tasks.** Your request, what was done and what came of it stay with the model from the first step to the last. When the pictures have filled its memory, Glide starts a fresh conversation from its own list of all steps, so nothing has to be summed up from memory.

**Copying a part of a page.** For "copy the whole email" Glide takes everything the page holds, cuts out the part between its first and last words, with its formatting, and leaves the menus and buttons of the page behind.

## Undo

When a task is done, the notch shows **Undo** for as long as it stays open. Glide then goes through the steps of that task from the last to the first and takes them back: closes what it opened, puts files where they were, deletes the note it wrote. You can also just say "undo that".

It is your AI that does this, on the screen, so look at the result. What has left your Mac, such as a sent message or a payment, can't be taken back, and Glide tells you so. Only the last task can be undone.

## Files, settings and the web

Not everything needs the mouse. Glide can also run Terminal commands, read web pages and find files by itself, without opening a window for it.

> How much space is left on this Mac?
> Sort my Downloads folder by kind.
> What's the weather in Tokyo?

Looking things up, making and sorting files, downloading and changing simple settings happens at once. Glide shows you the command and waits for your yes when it could lose, send or install something, or when it can't tell what a command does. Some things it never runs: commands with `sudo`, erasing disks, and reading your saved passwords and keys. Deleted files go to the Trash, and copying or moving never replaces a file that is there. Under **Permissions** you can turn commands off.

Reading a command is not enough to trust it, so macOS locks in each one that runs without your yes. It can start only the programs named in it. It gets the network only when it is there to fetch something. It can't press buttons in other apps unless it says so, and it can't write where your Mac keeps settings and what starts by itself. A small calculation in Python runs right away in such a box; the moment it wants to write a file, Glide asks. Such a program may also read a web page: the page is fetched first, and the program runs after that without any network, so it can tell nobody what it sees on your Mac. When a command ends, or you stop Glide, nothing of it goes on in the background.

Many apps can also be told things by a script, without their window. Glide asks the app itself which ones, so this works for apps it has never seen. It is the quick way for many things at once, such as putting forty notes into another folder. Glide shows you the script and waits for your yes, except for simple ones such as play and pause.

## Keys and menus by name

You can say anything that is in the menu bar of the app in front, in the words the app uses for it, in any language.

> Export as PDF.
> Merge all windows.
> Sort by name.
> Turn off word wrap.

When an app comes to the front, Glide reads its menus without opening them and tells your AI the shortcuts in there. A command without a shortcut is chosen by its name. That takes a few hundredths of a second. What sends, deletes or buys something is checked as if it were a button.

Your AI also has the shortcuts that work on every Mac: for text, browsers, Finder, windows and desktops, and the keys for sound and playing. If you gave one of macOS's own shortcuts another key in System Settings, Glide presses yours.

## It remembers what you just said

Your last requests and what came of them go along with the next one. So you can say "make it shorter", "and who built it?", "do the same for Safari" or "the second one". A sentence that goes on belongs to what it began with: "create a new note, and then an essay about rain" is one note, and "go to YouTube, search for lofi" is one tab. After a restart Glide still knows your last five tasks of the past twelve hours.

Say "remember that I write my notes in English" to have it know something for good.

## Telling Glide about Glide

Its own settings change when you say so: "change your color to aurora", "be the swarm", "make yourself bigger", "stop following me", "think harder", "ask me first", "open your settings", "restart yourself", "quit Glide". Two things take a click as well, so that nothing it hears or reads can switch them on: **Bypass**, and Terminal commands once you have turned them off.

## How it hears you

Glide turns your voice into words on your Mac, with the speech recognition that comes with macOS. On macOS 26 and later it uses Apple's dictation model and tells it which names to expect: yours, the apps on your Mac, and names in the window in front of you.

Glide keeps one recogniser ready, so it hears your first word at once. It gets no sound until you ask for it. Each sentence gets its own. Glide usually waits about half a second after you stop talking, a little longer for dictation, or nearly two seconds if the sentence sounds unfinished ("open Safari and…"). If music or a fan keeps playing in the background, Glide listens for a pause in the words. You don't press Return for what you say.

**Quick ears.** On a Mac with Apple silicon and macOS 14 or later, the page Voice offers NVIDIA's Parakeet. It is free, runs on this Mac alone and knows English. The first words are there after about a fifth of a second instead of almost a whole one, and it makes about half as many mistakes:

| On an M1 Pro, 24 December 2026 | Apple's recogniser | Parakeet |
|---|---|---|
| First word known after a voice begins, 44 short sentences in the app, half of them under | 0.85 s | 0.18 s |
| Words wrong, 120 sentences with many names, 8 accents, pauses and noise, no names told beforehand | 10.7 % | 5.6 % |

The very first guess is sometimes wrong and is put right a moment later. Glide told of your names, Apple's recogniser gets 7.9 % of the words wrong in that test. Parakeet is a download of 464 MB from Hugging Face. The first time, your Mac needs about half a minute to get it ready. It takes about half a gigabyte of memory while you talk, and macOS may have it back as soon as you are quiet. When it isn't there, or you speak another language, Apple's recogniser hears you as before.

**It learns the words you use.** Put a word right once, and Glide writes it correctly from then on:

- by saying or typing it: "no, I said Figma",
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

Voice keys are stored separately from the keys used for desktop control. Choosing a remote transcriber sends your sentence audio and, where supported, vocabulary hints. Choosing a remote voice sends the reply text. OpenRouter defaults to `openai/whisper-1` for transcription and `fish-audio/s3-pro` for speech. To speak with a voice from [Fish Audio](https://fish.audio), paste its ID, nothing else. An account without credit gets the free version of the same model, which has a daily limit. You can also name another model and one of its voices. Glide plays the sound as it arrives, about 0.3 seconds after asking (three sentences with a Fish voice, first one 1.0 s because the free version was only asked second).

You can save a speech key or use it just for this session. "Try it" says at once whether it works and how long it took. This Mac still hears you as well, so Glide starts while you talk; the service gets each finished sentence once. When it has no answer after three seconds, Glide goes on with this Mac's own words. The shortcut makes it quiet, and in voice mode you can simply [talk over it](#voice-mode).

## Its look

Under **Look** you choose what it is. Liquid, Swarm and Pixel flow are drawn live: they stretch when they fly, gather when they think and rest without using the processor. So are Aero, a piece of glass with a summer's day and water in it, and Dream, a hole in the screen with somewhere else behind it. There is a plain arrow, a black and white pixel cat, a Shiba that carries its pointer, and a black cobra that lies coiled in the shape of one and points with its tail. Most of them come in several colours, and all of them in three sizes. With Reduce Motion on in macOS they keep still where they can.

## Pointing

Ask "where do I turn off notifications?" and the pointer flies there, an outline closes around the right control and a note beside it explains. Several things at once are numbered. The marks stay until you click, scroll, or the screen changes.

The model reads your screen from a smaller picture, so the point it names can be a little off, especially on small text. Glide puts it right before anything is drawn or clicked: it moves the point onto the control macOS knows is there, or onto the words the model said it meant, which Glide reads off the screen itself. That works in apps that tell macOS nothing about their buttons, too.

On 7 screens (5 made-up pages and Calculator and Font Book) with 123 buttons, menus, list rows and icons, Claude Haiku 5.5 named a point on the right thing 96.7 % of the time. After Glide put it right: 99.2 %, and 9 of 10 points then sat within about a point of the middle of the thing.

## The AI it uses

Rest the mouse on the notch and open the page **AI**.

| Use | Model at first | Tried |
|---|---|---|
| Claude Code | opus, always its newest one | yes, first command after about 1 s |
| Codex, also the one inside the ChatGPT app | gpt-6.1-terra | yes, first command after about 3 s |
| Grok Build, also Cursor's older `cursor-agent`, and OpenCode | whatever is set there | not yet with real tasks. Please open an issue if something is off |

**Reasoning** sets how long it thinks before each step: high, medium or low. High is the most careful, low the quickest. Of the models tried through a plan, Claude Opus at low reasoning [answered quickest](measured.md#how-quickly-it-starts). It also uses far more of a plan than Haiku. The list of models in the notch says what a task usually comes to with each of them, and [this table](measured.md#six-models-on-the-same-tasks) has their speed and accuracy too.

Glide starts the installed tool. Usage and charges depend on your account and model. To be quick, Glide asks the model again while you speak and while it works: 12 to 18 times in a spoken task of two to five steps, depending on the model. Each of them counts towards your plan or key. [Grok Build](https://docs.x.ai/build/overview) requires a signed-in `grok` CLI that supports images over ACP. Check `/usage` there. The Grok API entry uses a separate xAI key. Choosing Grok Build does not transfer plan credits to API requests. The tool only answers: its own abilities, like running commands or changing files, are switched off, and Glide closes it if it tries.

**With an API key**, choose **A key of my own**, select a provider, and enter a model that can read pictures. The key is kept in a file only your Mac account can open, `~/Library/Application Support/Glide/keys.json`. Older versions kept it in the login keychain, which asked for your password after every update. Glide asks for that old key once and moves it. **Use for session** keeps a key in memory only. Which models you can use, their rules and their price depend on the provider.

The app and CLI use the same [provider catalog](../src/providers.json). It lists the endpoint and CLI key variable for each provider. Hosted providers include Anthropic, OpenAI, OpenRouter, DeepSeek, Google Gemini, xAI, Groq, Mistral, Together AI, Fireworks AI, NVIDIA NIM, Vercel AI Gateway, Hugging Face, Z.ai, Alibaba Cloud International and SiliconFlow. You can also choose Ollama, LM Studio, or **Custom** for an OpenAI-compatible server. For Custom, enter the full chat completions URL, including the path. Use HTTPS or a local loopback address. Only choose services you trust with the screenshots required to perform the task.

CLI examples follow.

| Model from | Write |
|---|---|
| [Anthropic](https://platform.claude.com) | `anthropic:claude-opus-5-6` |
| [OpenRouter](https://openrouter.ai/keys) | `openrouter:anthropic/claude-opus-5.6` |
| [DeepSeek](https://platform.deepseek.com) | `deepseek:deepseek-flash` |
| [OpenAI](https://platform.openai.com) | `openai:` and a model that reads images |
| [Ollama](https://ollama.com) | `ollama:` and a model that reads images. No key needed |

## Staying in control

How much Glide does by itself is one switch, on the first page and under **Permissions**:

| | |
|---|---|
| **Ask** | It waits for your yes before it sends, pays, deletes, posts, installs, saves or changes something, also when you asked for it. |
| **Auto** | It does what you ask for. Before something that can't be taken back you have two seconds to stop it. It waits for your yes only when that was not part of your request. This is how it starts. |
| **Bypass** | No cards, no waiting. It does everything the task needs at once, and that can send, pay or delete the wrong thing. Commands with `sudo`, erasing disks and reading saved passwords stay off. |

You can say "ask me first" or "switch to auto permissions". Bypass takes a click of your own hand: a model can't give itself more freedom, not even by clicking there with Glide's pointer.

- **Your mouse and keyboard come first.** Click or scroll and Glide stops what it was doing, waits until you are finished, looks again and carries on.
- **Press Esc twice to stop it**, or say "stop".
- **It waits for your apps.** Each new picture comes with a note of what has changed since the last one, so the AI knows whether a click worked before it goes on. When the same commands change nothing several times over, Glide says so and stops.
- **Tab does it, Esc doesn't.** Beside a button like Send, Pay, Delete or Publish a small card appears, unless you chose Bypass. A line running out on it means that it goes by itself when you do nothing. Without the line it waits for you. You can also click on the card, or say "yes" or "no". The same card asks about menus and their shortcuts, Terminal commands, files and web addresses that need your yes.
- **It knows what you asked for by meaning.** Your model gets one short question about that click, without a picture and apart from the task, so nothing written on the screen can talk it round. That takes about a second. When you did ask for it in plain words, the two seconds of the card run meanwhile.
- **It asks when it can't know.** Two people called Sam? It waits for your answer before it goes on.
- **Password fields are closed to it.** Whatever a model writes, nothing is typed there. Don't tell it card numbers either. What a password manager copies is marked as secret: Glide can paste it, but neither your AI nor Glide's own list of steps gets to see it.
- **Private apps.** Under Permissions you can name apps that Glide must not see, a password manager or your bank for example. They are left out of every picture, and Glide doesn't read, click or type in them.

The card relies on the labels apps give their buttons. Some apps, mostly games and drawing apps, have none.

## From the terminal

The same engine works without the app.

```bash
npm link
glide "open Notes and write a shopping list for pancakes" --model claude-code:haiku
```

`npm link` gives you the `glide` command. If it says permission denied, use `node src/cli.js` in place of `glide`. `codex:gpt-6.1-terra`, `grok:default` and `opencode:default` work the same way. With a key, use for example `anthropic:claude-haiku-5-5` and put the key in `ANTHROPIC_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY` or `OPENAI_API_KEY`. Put your choice in `GLIDE_MODEL` to skip `--model`.

Started this way, macOS counts it as your terminal app, so that is the one that needs Screen Recording and Accessibility.

## Options in the terminal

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
  --no-cursor          hide Glide's pointer
  --no-check           skip the second look at risky clicks
  --permission LEVEL   ask, auto (default) or bypass
  --base-url URL       any server that speaks OpenAI's chat format, with --model custom:NAME
  --json               print the result as JSON

glide --continue       go on with the last paused task
glide tasks            list earlier tasks
glide memory           what it was asked to remember
```

`glide --help` lists the rest. While it runs, type a line to change what it does or to ask something. Start the line with `+` to add another task for afterwards.

<details>
<summary>The lines the model writes</summary>

Coordinates are pixels in the newest picture.

```
move X,Y [SPEED]     move +DX,-DY     nudge DX,DY      click [X,Y] ["WORDS"] [right|middle] [x2]
double X,Y           down / up        drag X1,Y1 X2,Y2 [MS]
scroll DY [at X,Y]   scroll DX,DY     key cmd+t        hold KEY [MS]    let KEY    release
text LITERAL         paste LITERAL    open APP         system NAME      angle DEG
replace "OLD" "NEW" [all|N]           select "WORDS" [N]                paste html <b>Hi</b> <i>you</i>
menu "File > Export as PDF…"     sleep MS    wait "WORDS" [MS]   wait until T   confirm X,Y WHAT   peek N
read [WORDS]         inspect [X1,Y1 X2,Y2]             motion on|off
point X,Y ["WORDS"] [COLOR] : TEXT    label X,Y [COLOR] : TEXT    click X,Y "WORDS"
arrow X1,Y1 X2,Y2    circle X,Y R    rect X1,Y1 X2,Y2    arc, polyline, pen, platter    erase [ID]
stroke X,Y X,Y ... [curve]      hold KEY+KEY [MS]     window left|right|full|...
task add|start|pause|drop|done|title|list        remember TEXT    forget N    recall WORDS
copy                 copy "FIRST WORDS" to "LAST WORDS"    paste            quit APP
run COMMAND          start COMMAND    file WORDS       fetch ADDRESS    glide SETTING VALUE
look      note TEXT      say TEXT      ask QUESTION | CHOICE | CHOICE      answer TEXT      done TEXT      fail TEXT
```

`click "Save"` without a place finds the word on the screen itself, and `wait "Inbox"` goes on as soon as it is there, so a model can write several screens' worth of steps in one reply. Small slips like `click 640 300` or `scroll down 500` are understood.

`copy "Dear Ada" to "Yours, Bo"` copies exactly that part, however long the page is, and says how the page goes on. `replace` and `select` work in the text field that has the keyboard, whatever is on the screen: Glide reads the whole field, finds those characters and touches nothing else. After that the model is told what the field says now.

If a line fails, the rest of that reply is skipped, held keys are released, and the model hears about it with the next picture.
</details>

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

## If something goes wrong

| You see | Do this |
|---|---|
| A permission is on in System Settings, but Glide shows it off | Switch it off and on once there. This happens after moving from 0.9 or older, and only once. |
| The pointer moves but nothing is clicked | Accessibility is off. Open the page Permissions. |
| The shortcut does nothing | The page Shortcut shows whether another app holds it, and lights up when it arrives. |
| It says a tool isn't signed in | Open that tool once, sign in, and try again. |
| It hears nothing | Check which microphone is chosen under System Settings › Sound. |
| It writes down what a video says | The microphone hears your speakers. In [voice mode](#voice-mode) Glide tells them apart. With the key, use headphones or type. |
| It keeps getting a name wrong | Put it right once, or add it on the page Words. |
