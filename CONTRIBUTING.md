# Helping with Glide

Bug reports help most, above all the messy ones: what you said, what you had on the screen, and what Glide did. There is a [form for it](https://github.com/mzyazuan12/glide/issues/new/choose).

## Changing the code

You need a Mac, Apple's command line tools (`xcode-select --install`) and [Node](https://nodejs.org) 20 or later.

```bash
git clone https://github.com/mzyazuan12/glide
cd glide
./build.sh
npm test
open Glide.app
```

[Which file does what](docs/code.md) is a good place to start.

- **Tests never touch your Mac.** They use a pretend screen, and need no account. Please add one that fails without your change.
- **No recipes for single apps or sites.** What helps in one app should help in others too.
- **Measure before you say faster.** Numbers in the documentation say what they were measured with, and when.
- **Short words, short comments.** Read the file you change first and write like it.
- For something larger, open an issue first, so that nobody works for nothing.

The pointers and the icon of the ready-made app are not in this repository. Your build shows a plain flat arrow; everything else is the same.

By sending a change you agree that it is published under the [MIT licence](LICENSE).
