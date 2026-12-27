<div align="center">

<img src="docs/logo.png" alt="Glide logo" width="200">

# Glide

**Control your Mac by voice, with the AI you already have.**

Say or type what you want. Glide's own pointer clicks, types and shows you around<br />
in your real apps, while you watch.

[![MIT licence](https://img.shields.io/badge/licence-MIT-2ea44f?style=flat-square)](LICENSE)
[![macOS 13 or later](https://img.shields.io/badge/macOS-13%20or%20later-8b949e?style=flat-square&logo=apple)](#get-started)
[![Latest release](https://img.shields.io/github/v/release/mzyazuan12/glide?style=flat-square&label=release&color=5b6ee1)](https://github.com/mzyazuan12/glide/releases/latest)

<a href="#get-started"><img alt="Get started" src="https://img.shields.io/badge/Get%20started-5b6ee1?style=for-the-badge" height="40"></a> <a href="https://github.com/user-attachments/assets/c55aff81-8f23-4b7c-b17f-572c12b7ce2b"><img alt="Watch the film" src="https://img.shields.io/badge/Watch%20the%20film-30363D?style=for-the-badge" height="40"></a> <a href="https://github.com/mzyazuan12/glide/releases/latest"><img alt="Download" src="https://img.shields.io/badge/Download-30363D?style=for-the-badge" height="40"></a>

<br />

<img src="docs/look.png" alt="Glide in the notch: listening with a first step done, answering a question while it works, a finished task with its Undo button, and the page with its nine looks" width="1000">

<sub>Glide 0.10, photographed from the app. The film still shows 0.9.</sub>

</div>

## What Glide does

Tap the right Option key and talk:

> Open Notes, make a new note called Groceries, and write what I need for pancakes.

Notes opens while you are still talking. Glide starts a part of your sentence as soon as it is clear, and one short line says what it is doing. Say something more halfway ("oh, and add coffee") and it adds that. Ask it something halfway and it answers without stopping its work. When it's done, **Undo** in the notch takes the task back.

It works with Claude Code, Codex and other AI tools you already have, or with a key of your own.

## Get started

You need a Mac with macOS 13 or later and an AI tool or a key. On a Mac with Apple silicon, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/mzyazuan12/glide/main/install.sh | bash
```

It puts the newest Glide in your Applications folder and opens it. Then Glide walks you through the rest in the notch: which AI steers it, what macOS has to allow, and the shortcut.

You can also download `Glide.zip` from [Releases](https://github.com/mzyazuan12/glide/releases) yourself. Glide is not notarised by Apple, so open that copy the first time under System Settings › Privacy & Security › Open Anyway. Everything it needs is inside, Node included.

**Coming from 0.9 or older?** macOS asks for the permissions one last time. From 0.10 on every version carries the same signature, so updates keep them.

## Things to say

| | |
|---|---|
| **Do it for me** | "Reply to Sam that I'm ten minutes late." |
| | "Fill in this form with the numbers from my note." |
| **Show me** | "Where do I turn off notifications?" The pointer flies there and explains. |
| **Files and settings** | "Sort my Downloads folder by kind." |
| | "Make a folder for each month in Pictures." |
| **In one breath** | "Open Notes and write down buy oat milk, and then go back to my mail." |
| **Just tell me** | "What's the weather in Tokyo?" |
| | "How much space is left on this Mac?" |
| **Long jobs** | "Copy my second email into a new document, all of it in Times New Roman." |
| **While it works** | "How far are you?" "Use the blue one instead." |
| **Afterwards** | "Now do the same for the third one." "Undo that." |
| **Change Glide** | "Be the cobra." "Make yourself smaller." "Ask me first." |

## What it can do

- **It acts while you talk.** The model writes one command per line, and each line runs the moment it is written. While that goes on, the next picture and your next words are on their way to it already. What holds nothing to do, such as a cough or a stray word, is ignored.
- **It keeps listening.** After one tap the microphone stays open until you switch it off, and [you just talk](docs/guide.md#voice-mode), also over its answers. A small bar of glass shows your words and what it is doing, and it leaves alone what you say to others.
- **One long conversation.** "It", "the second one" and "the same again" mean what you think, also in long tasks and [in the next one](docs/guide.md#it-remembers-what-you-just-said).
- **Undo.** One press in the notch [takes back what the last task did](docs/guide.md#undo), as far as that is possible.
- **It knows the shortcuts.** Those that work on every Mac, and those of the app in front, [read from its menus](docs/guide.md#keys-and-menus-by-name) in your language.
- **Its own pointer, in nine looks.** Liquid, Swarm, Pixel flow, Aero, Dream, Cobra, Pixel cat, Shiba and a plain arrow, in three sizes. They move live, and within 15 seconds after the last movement they stop using the processor.
- **More than clicking.** It can run Terminal commands, read web pages, find and sort files [without opening a window](docs/guide.md#files-settings-and-the-web).
- **It hears you on your Mac.** With NVIDIA's Parakeet, a free download inside Glide, the first word is there [after about a fifth of a second](docs/guide.md#how-it-hears-you). It learns the names you correct.
- **Also in Claude and in the terminal.** Claude can use Glide [as a tool](docs/guide.md#inside-claude), and `glide "..."` works [without the app](docs/guide.md#from-the-terminal).

Every setting is in the notch, and every one is explained in the [guide](docs/guide.md).

## Which model

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/models-dark.svg">
  <img src="docs/models-light.svg" alt="Two charts of six models, all at low reasoning, on the same 12 spoken tasks, against how much a task uses. Speed: Claude Opus is the quickest, done 2.8 seconds after the last word. Score: Opus, Sonnet and GPT-6.3 Astra got 12 of 12 right.">
</picture>

Six models got the same 12 spoken tasks of two to five steps on 26 December 2026, at low reasoning, Claude through Claude Code and GPT through Codex. The percentages are estimates for **one action**, such as "go to Chrome", while Glide is running. The first one after it starts takes more, because the model is told its instructions then:

| Model | Right | Done after the last word | One action, of the five-hour limit on Claude Max 5x | One action, of the five-hour limit on Claude Pro |
|---|---|---|---|---|
| **Claude Opus 5.6 low** | 12 of 12 | 2.8 s | 0.04 % | 0.2 % |
| Claude Sonnet 5.6 low | 12 of 12 | 5.2 s | 0.02 % | 0.1 % |
| Claude Haiku 5.5 low | 10 of 12 | 6.2 s | 0.001 % | 0.007 % |

| Model | Right | Done after the last word | One action, of the weekly limit on ChatGPT Pro 5x | One action, of the weekly limit on ChatGPT Plus |
|---|---|---|---|---|
| GPT-6.3 Astra low | 12 of 12 | 9.8 s | up to 0.03 % | up to 0.15 % |
| GPT-6.2 Sol low | 10 of 12 | 6.9 s | up to 0.008 % | up to 0.04 % |
| GPT-6.1 Terra low | 11 of 12 | 26.6 s, held up by Codex | up to 0.002 % | up to 0.01 % |

Opus is the quickest and uses about 40 times as much as Haiku for a whole task. It ran with a fix that 0.11.1 brings, the others with 0.11.0. Pro and Plus are worked out from the larger plans, which were measured. With 12 tasks each, one more or less right says little. [How it was measured](docs/measured.md#six-models-on-the-same-tasks).

## Good to know

- **You decide how much it does by itself**: ask first, automatic, or no questions at all. Before a Send, Pay or Delete [a small card appears beside the button](docs/guide.md#staying-in-control): Tab does it, Esc doesn't.
- **Your hands come first.** Click or scroll and Glide waits for you. Press Esc twice and it stops.
- **Password fields are closed to it**, and you can name [apps it must not see](docs/guide.md#staying-in-control).
- **It makes mistakes**, and more of them with a small model. Look at the result yourself when it matters. What was tried, and how it went, is under [What was measured](docs/measured.md).
- **What it costs** depends on your AI plan or key. Glide itself is free. It asks the model often to be quick, about 12 to 18 times in a spoken task. [What each model usually uses](#which-model).

If something doesn't work, the [guide](docs/guide.md#if-something-goes-wrong) has the usual causes.

## Glide and Skydive

Skydive is OpenAI's live computer use in ChatGPT. Glide is an independent, open source take on the same idea, written from scratch from what OpenAI has described and how the app behaves. It contains no OpenAI code and is not affiliated with or endorsed by OpenAI.

| | Skydive | Glide |
|---|---|---|
| Price | Part of ChatGPT Pro, from $100 a month | Free. It uses the AI plan or key you have |
| Time | 5 hours a week on the $100 plan | No limit of its own |
| Model | OpenAI's | Yours to choose |
| Source code | Not published | Here, MIT licence, except the designs of the pointers |
| Runs on | Mac and Windows | Mac |
| Talking to it while it works | Yes | Yes |

Prices and limits are from [OpenAI's announcement](https://openai.com/index/meet-skydive/) and [pricing page](https://chatgpt.com/pricing) on 21 December 2026. Skydive also comes with ChatGPT Business Premium, and Plus subscribers can try it for 60 minutes a week until 2 January 2027. One person gave both the same 20 tasks by voice on 26 December 2026. **Skydive was ahead of Glide 0.10**: it got all 20 right and Glide 17, and where both were right it was done 2.7 seconds after the last word and Glide after 3.6, both middle values. Glide has become quicker since, but the two have not been compared again. [How it went](docs/measured.md#beside-skydive).

## Privacy

What you say is turned into words on your Mac. The sound never leaves it, unless you pick a speech service: then that company gets each sentence you say, and the words you added under Your words. The words go to your model with the task. In [voice mode](docs/guide.md#voice-mode) every sentence said near your Mac goes there too, with a picture of the screen, because the model decides whether it was meant for Glide. While another app uses the microphone, Glide takes nothing (macOS 14.2 or later). The names Glide learned stay in `~/.glide/words.json` and are not sent anywhere: they only help the recogniser on your Mac.

Pictures of your screen and the names of your open apps, without the ones you marked as private, go to the AI you picked and nowhere else, and only while Glide works. Glide doesn't keep them. So do your last requests and what came of them, so that it knows what "it" and "the second one" mean. Tasks and the things you asked it to remember stay in `~/.glide/tasks.json`. What a Terminal command prints and the words of a page Glide reads go to the AI you picked too. What Glide copies for a task is told to the AI as well, except what a password manager marks as secret. The ready-made app asks GitHub for the newest version when it opens and every six hours, and sends nothing about you with that. Movies are only made with `--record`.

## Development

On an Intel Mac, or to change something, build it from the source. You need Apple's command line tools (`xcode-select --install`) and [Node](https://nodejs.org) 20 or later.

```bash
git clone https://github.com/mzyazuan12/glide
cd glide
./build.sh
open Glide.app
```

It takes about a minute. `./build.sh release` also makes the `dist/Glide.zip` that is on the Releases page.

A build of your own is signed for your Mac only, so macOS asks for the permissions again after each build. To avoid that, put a code signing certificate of your own in `~/.glide-signing`, or in a folder named by `GLIDE_SIGNING`: the files `sha1`, `password` and `glide.keychain-db`.

`npm test` runs the tests. They use a pretend screen, so your mouse stays still, and they need no account. [Which file does what](docs/code.md) is on its own page, and [Helping with Glide](CONTRIBUTING.md) says how to send a change. What is new in each version is in the [changelog](CHANGELOG.md).

## Licence

The code in this repository is under the [MIT licence](LICENSE). The pointers of the ready-made app (Liquid, Swarm, Pixel flow, Aero, Dream, Cobra, Pixel cat, Shiba and Arrow) are not part of it. Their code and drawings are not published, they come with the free download, and all rights to them are reserved, also in pictures of them, such as the icon and those on this page. Glide built from this code shows a plain flat arrow. Quick ears are [Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) by NVIDIA, prepared for Macs by [FluidInference](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml), both under CC BY 4.0. They are not part of the app: Glide downloads them when you ask for them.
