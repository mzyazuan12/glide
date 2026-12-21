# Glide

Glide lets an AI model use your Mac. Tell it what you want, out loud or by typing, and it moves the mouse, clicks and types in your real apps while you watch.

![Glide's yellow pointer above a lake at sunrise, next to the name Glide](docs/cover.jpg)

It is a small glass bar at the top of your screen. Press Control+Space and talk:

> File the invoices in Taxes 2026, then tell Sam.

Your words appear as you say them, and Glide starts getting ready while you are still speaking. Say something more halfway ("oh, and tell him they're early") and it adds that. When it can't know what you mean, it asks in the bar, and you answer by talking, typing or clicking one of the choices.

The yellow arrow is Glide's own pointer, so you can always tell its moves from yours. The clicks and key presses are real ones.

The whole control engine is here: the part that watches the screen, reads the model's commands, moves the mouse and types, and the checks that keep it safe. You plug in the model. That can be Claude, an OpenAI model, DeepSeek, anything on OpenRouter, or one running on your own machine with Ollama. There is no account and no server in the middle: your Mac talks straight to the model you choose.

## Setup

You need a Mac with macOS 13 or later, [Node](https://nodejs.org) 20 or later, and a key for the model you want to use.

**1. Install Apple's command line tools**, if you don't have them yet. They compile the app.

```bash
xcode-select --install
```

**2. Get Glide and build it.** This takes under a minute.

```bash
git clone https://github.com/mzyazuan12/glide
cd glide
./build.sh
open Glide.app
```

You can move Glide.app to your Applications folder.

**3. Pick a model and paste its key** in the window that opens. The key is kept in your Mac's keychain.

| Model from | Write |
|---|---|
| [Anthropic](https://platform.claude.com) | `anthropic:claude-haiku-5-5` |
| [OpenRouter](https://openrouter.ai/keys) | `openrouter:anthropic/claude-haiku-5.5` |
| [DeepSeek](https://platform.deepseek.com) | `deepseek:deepseek-flash` |
| [OpenAI](https://platform.openai.com) | `openai:` and a model that reads images |
| [Ollama](https://ollama.com) | `ollama:` and a model that reads images. No key needed |

**4. Allow what macOS asks for.** In System Settings → Privacy & Security, turn on Glide under **Screen Recording** and **Accessibility**, then quit Glide and open it again. The **Microphone** question comes the first time you talk.

**5. Press Control+Space and say what you want.** If another app already uses that shortcut, Glide takes the next free one. Settings shows which, and lets you change it.

### In the bar

| | |
|---|---|
| Control+Space | open the bar and listen. Again: stop listening, and put the bar away when nothing is being done |
| Return | do what you typed. While it works: change what it is doing |
| Option+Return | do this afterwards |
| Esc | stop, or put the bar away |
| Click the yellow arrow | settings, keep the microphone on, quit |

The microphone switches itself off after a minute in which nobody says anything.

Waiting for you, the bar takes less than 30 MB of memory. The engine starts when you talk or type and leaves again a minute after the work is done.

### If something goes wrong

| You see | Do this |
|---|---|
| `The screen stream did not start in time` | Screen Recording is off, or Glide hasn't been opened again since you turned it on. |
| The pointer moves but nothing is clicked | Accessibility is off. |
| Both are on and it still doesn't work | You built Glide again, so macOS sees a new app. Remove Glide from both lists with the − button and add it again. |
| It hears nothing | Check Microphone in Privacy & Security, and which microphone is chosen under Sound. |
| It writes down what a video says | The microphone hears your speakers. Use headphones, or type. |
| `Build the native helper first` | Run `./build.sh` in the `glide` folder. |

## From the terminal

The same engine works without the bar.

```bash
npm link
export ANTHROPIC_API_KEY=your-key
glide "open Notes and write a shopping list for pancakes" --model anthropic:claude-haiku-5-5
```

`npm link` gives you the `glide` command. If it says permission denied, use `node src/cli.js` in place of `glide`. The other keys are `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY` and `OPENAI_API_KEY`. Put your choice in `GLIDE_MODEL` to skip `--model`.

Started this way, macOS counts it as your terminal app, so that is the one that needs Screen Recording and Accessibility.

## Staying in control

- **Your mouse and keyboard come first.** Click or scroll and Glide stops what it was doing, waits until you are finished, looks again and carries on.
- **Press Esc twice to stop it**, or say "stop".
- **It checks before risky clicks.** On a button like Send, Pay, Delete or Publish it shows a countdown. Tab means go now, Esc means don't. If the click isn't something you asked for, it asks and waits for your answer.
- **You can change your mind.** Say it or type it while it works ("use the blue one instead"). In the terminal, start the line with `+` to add another task for afterwards.
- **It asks when it can't know.** Two people called Sam? It waits for your answer before it goes on.
- Don't use it for passwords or card numbers. It is told never to type them.

The countdown relies on the labels apps give their buttons. Some apps, mostly games and drawing apps, have none.

## Speed

Most tools like this take a screenshot, wait for the model, do one action, then take another screenshot. Glide sends the newest picture of the screen, and the model answers with short lines such as `click 412,233`. Each line runs as soon as it is written, while the model is still writing the next one.

So the speed depends mostly on how quickly your model starts answering. Same screen, six tries each, 17 December 2026:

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
| Price | Part of ChatGPT Pro, from $100 a month | Free. You pay for the model you use |
| Time | 5 hours a week on the $100 plan | No limit of its own |
| Model | OpenAI's | Yours to choose |
| Source code | Not published | Here, MIT licence |
| Runs on | Mac and Windows | Mac |
| Talking to it while it works | Yes | Yes |

Prices and limits are from [OpenAI's announcement](https://openai.com/index/meet-skydive/) and [pricing page](https://chatgpt.com/pricing) on 21 December 2026. Skydive also comes with ChatGPT Business Premium, and Plus subscribers can try it for 60 minutes a week until 2 January 2027. We haven't measured the two against each other. Skydive's model was trained for this job and yours probably wasn't, so expect Skydive to be faster and more accurate.

## Options

```
glide "TASK" --model PROVIDER:MODEL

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
point X,Y [COLOR] : TEXT    label X,Y [COLOR] : TEXT
arrow X1,Y1 X2,Y2    circle X,Y R    rect X1,Y1 X2,Y2    arc, polyline, pen, platter    erase [ID]
task add|start|pause|drop|done|title|list        remember TEXT    forget N    recall WORDS
look      note TEXT      say TEXT      ask QUESTION | CHOICE | CHOICE      done TEXT      fail TEXT
```

If a line fails, the rest of that reply is skipped, held keys are released, and the model hears about it with the next picture.
</details>

## Privacy

What you say is turned into words on your Mac, by the speech recognition that comes with macOS. The sound never leaves it. The words go to your model with the task.

Pictures of your screen go to the model you picked and nowhere else. Glide doesn't keep them. Tasks and the things you asked it to remember stay in `~/.glide/tasks.json`. Movies are only made with `--record`.

## The code

| File | What it does |
|---|---|
| `native/glide-bar.swift` | the bar: the glass, the microphone, your words, settings |
| `src/bar.js` | connects the bar to the engine |
| `native/livedesk.m` | the helper: watches the screen, moves the mouse, types, draws the pointer |
| `src/loop.js` | the main loop |
| `src/grammar.js`, `src/line-stream.js` | reads the model's lines as they arrive |
| `src/desk.js` | talks to the helper |
| `src/model.js` | talks to the model |
| `src/safety.js` | the second look at risky clicks |
| `src/tasks.js`, `src/recorder.js`, `src/hearing.js`, `src/callouts.js` | tasks and memory, movies, sound, marks on screen |
| `src/host.js`, `src/cli.js` | one run from start to end, and the command line |

`npm test` runs the tests. They use a pretend screen, so your mouse stays still.

## Licence

MIT
