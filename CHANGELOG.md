# What changed

## 0.11.2

27 December 2026.

- **Its voice no longer stutters.** Glide unpacked the sound byte by byte in the part of the app that also draws and listens, which kept a whole processor core busy and tore holes into the speech. That now happens beside it, for about a fortieth of the work, and the rest of an answer is fetched while its first sentence is still heard.
- **It goes on working while you hold the key.** In each pause it does everything you have said so far. Before, it kept the last step back until you let go.
- **Long talks with the key held stay whole.** With Parakeet, words could get lost after about 15 seconds, or change while you were silent.

## 0.11.1

26 December 2026.

- **You see your words again while you say them**, in one quiet line. Glide gets them first and draws them after that, so it starts just as early.
- **It keeps listening after a task.** One tap of the shortcut and the microphone stays open until you switch it off. Before, it closed some seconds after "done". If you want that back: **After a request**, **Stop**, in the notch.
- **It hears you while it talks.** Talk over its answer and it falls silent. Before, it heard nothing until it had finished speaking.
- **You can always type in the notch.** After a task had begun, the line took the cursor but not the keys.
- **The bar of voice mode is clear glass** with light along its edge.
- **A new Glide starts with the newest Claude Opus**, at low reasoning, instead of Haiku. It is quicker and uses about 40 times as much of your plan. What you have chosen already stays.
- **The list of models says how much of your plan a task usually takes** with each of them.
- **Copying keeps the sign in front**: the + of a phone number, the $ of a price. Glide used to drop it.
- **It waits for the window** of an app that runs without one, before it presses anything.
- **An app that is slow to come gets its own words.** Glide took the window still in front for the new one, and could type into it.
- **It says done when the page is there**, not while it still loads. It waits two seconds for that at most.
- **It does not say done right after a paste it could not see arrive.** It looks first.

## 0.11.0

26 December 2026.

- **It is done sooner after your last word**: 3.8 seconds instead of 5.2, the middle of [24 spoken tasks](docs/measured.md#after-your-last-word). While you speak, up to three answers are written at once, and each also says what would be left if you stopped there.
- **What you say is no longer written down.** One line on glass says what Glide is doing.
- **One small card asks before what cannot be taken back.** Tab does it, Esc doesn't, and a spoken yes counts.
- **Words that hold nothing to do are ignored**, also when you called Glide with the key.
- **The first words after a pause come at once.** The speech model stays ready.
- **The newest Claude models work with a key of your own.**
- **A word that was heard wrongly at first does no harm.** Recognisers take words back while you speak. What Glide planned for the wrong word is dropped instead of carried out.
- **No click into an old list.** After a search or a new page, "the second one" waits for the new list.
- **Nothing twice when an answer gets lost.** When macOS does not say whether a step worked, Glide looks before it repeats it.
- **It waits for a page that still loads**, instead of asking the model about half a page.
- **Apps are found however their name is written**, and when two fit, Glide asks which one you mean.
- **The app you name is the app it uses.** It no longer puts a note into Notes when you asked for another app, and it tries a name it does not know before it asks.
- **It can ask any app what scripts it takes**, for many things at once without the window.

## 0.10.0

25 December 2026.

- **It lives in the notch.** Talk, type, see earlier tasks and change every setting there.
- **Voice mode has a small bar of its own.** The microphone stays open, the bar shows what is heard and how far the task is, and what you say to others is left alone. It hears you over a film and takes nothing during a call. Turn it on in the notch, or tap the shortcut twice.
- **A new engine: one loop and one conversation.** The model sees the screen, writes one command per line, and each line runs the moment it is written. Everything that used to guess beside it is gone: the word lists, the game player, the learning from tutorials, the sites it kept, and "Hey Glide".
- **It works while you are still talking**, and does each thing once. The next step goes off as soon as the screen reacts.
- **Ask it something while it works** and it answers without stopping. Tell it a change and it takes that in.
- **Undo in the notch** takes back what the last task did.
- **Long tasks keep their thread.** When the pictures have filled the model's memory, a fresh conversation starts from the list of all steps.
- **It copies exactly the part you mean**, such as a whole email without the buttons around it, with its formatting. What a password manager marks as secret stays unseen.
- **Full Disk Access** is one of the permissions in the setup now, if you want Glide to reach all your files.
- **Shortcuts**: those of every Mac, and those of the app in front, read from its menus, in the version and language you have. Sound and playing, too.
- **Terminal commands and web pages** without opening a window, each command locked in by macOS.
- **Nine looks for its pointer**, drawn live: Liquid, Swarm, Pixel flow, Aero, Dream, Cobra, Pixel cat, Shiba and the arrow. A new icon to go with them.
- **Quick ears**: NVIDIA's Parakeet as a free download, for English. The first word shows after about a fifth of a second.
- **Ask, Auto or Bypass**: how much it does by itself. Risky clicks are judged by meaning, in a separate short question.
- **Private apps** that it never sees.
- **Updates keep your permissions**, because every version now carries the same signature.

## 0.9.5

23 December 2026. Answers appear while they are written. No more questions from the keychain. Repeating something on purpose works again.

## 0.9.4

23 December 2026. The pointer rests beside the camera. Fewer keychain questions.

## 0.9.3

23 December 2026. Tasks show in the notch, talking is quicker, and more models can steer it.

## 0.9.2

23 December 2026. Quicker start when you talk; what you say while it starts is kept.

## 0.9.1

23 December 2026. The same thing is no longer done twice by accident.

## 0.9

22 December 2026. Speech services of your own, and answers read aloud.

## 0.8

22 December 2026. Updates itself with one click.

## 0.7

22 December 2026. A game player for three-lane runners.

## 0.6

21 December 2026. The pointer is the app. A first-time setup, listening that learns your words, exact pointing.

## 0.4

21 December 2026. A small bar you talk to, and questions when it isn't sure.

## 0.3

19 December 2026. Asks before what you didn't ask for, keeps tasks, reads, records and hears.

## 0.2

19 December 2026. Types while the model writes, and sees every small change.

## 0.1

17 December 2026. The first version: fast live control for the Mac.
