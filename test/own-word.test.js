"use strict";
// Before a click that cannot be undone, a second opinion says what the thing is and which word of the user asks for it. Glide decides from that.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createSafetyJudge, riskyWord, askedFor } = require("../src/safety");

const about = async (reply, { request = "how far is it to the lake", label = "Remove stop 2", steering = [] } = {}) =>
  createSafetyJudge({ stream: async function* () { for (const piece of reply.match(/[\s\S]{1,7}/g) || []) yield { text: piece }; } })({ request, steering, action: `click "${label}"`, label });

test("what was only tried out may go, what is kept needs the user's own word", async () => {
  assert.deepEqual(await about("WHERE: a route planner | THING: temporary | WORD: none | WHY: Only a stop of the route."), { verdict: "ok", reason: "" });
  assert.deepEqual(await about("WHERE: the calendar | THING: kept | WORD: none | WHY: You only wanted to see it.\n", { label: "Delete Event" }), { verdict: "stop", reason: "You only wanted to see it." });
  assert.deepEqual(await about("**WHERE:** the calendar | **THING:** kept, an event | **WORD:** \"delete\" | **WHY:** asked for", { request: "delete the event Dentist", label: "Delete Event" }), { verdict: "ok", reason: "" });
  assert.equal((await about("WHERE: Papierkorb | THING: kept | WORD: räum, leer | WHY: -", { request: "räum den Papierkorb leer", label: "Empty Trash" })).verdict, "ok");
});

test("a word the user never said is no permission", async () => {
  assert.equal((await about("WHERE: a list | THING: kept | WORD: remove | WHY: they want it gone", { request: "what is on my list", label: "Remove Bread" })).verdict, "stop");
  assert.equal((await about("WHERE: a list | THING: kept | WORD: move | WHY: -", { request: "remove nothing yet", label: "Remove Bread" })).verdict, "stop"); // half a word is not the word
  assert.equal((await about("WHERE: a list | THING: kept | WORD: | WHY: -", { label: "Remove Bread" })).verdict, "stop");
  assert.equal((await about("WHERE: a list | THING: kept | WORD: scrap | WHY: -", { request: "read me the list", steering: ["scrap the bread"], label: "Remove Bread" })).verdict, "ok"); // said while it worked
  assert.equal((await about("WHERE: リスト | THING: kept | WORD: 削除 | WHY: -", { request: "リストからパンを削除して", label: "パンを削除" })).verdict, "ok"); // no spaces between words
  assert.equal((await about("WHERE: リスト | THING: kept | WORD: 削除 | WHY: -", { request: "リストを見せて", label: "パンを削除" })).verdict, "stop");
});

test("sending, paying and publishing always have to be asked for", async () => {
  for (const label of ["Send", "Place order", "Publish", "Install Now"]) assert.equal((await about("WHERE: a form | THING: temporary | WORD: none | WHY: not asked", { label })).verdict, "stop", label);
});

test("half an answer or none leaves it to the words alone, and a shorter one still counts", async () => {
  for (const reply of ["", "WHERE: a list | THING: kept", "THING: maybe | WORD: none", "I can't tell."]) assert.equal((await about(reply)).verdict, "unknown", reply);
  assert.deepEqual(await about("STOP: nobody asked for it"), { verdict: "stop", reason: "nobody asked for it" });
  assert.equal((await about("OK")).verdict, "ok");
});

test("a no of the user counts, whatever word is named", async () => {
  const says = async (request, word, label, steering = []) => (await about(`WHERE: a mail | THING: kept | WORD: ${word} | WHY: -`, { request, label, steering })).verdict;
  assert.equal(await says("Write a reply to Anna but don't send it", "reply", "Send"), "stop");
  assert.equal(await says("Write a reply to Anna but don't send it", "send", "Send"), "stop");
  assert.equal(await says("put the shoes in the cart but do not buy them", "put", "Buy now"), "stop");
  assert.equal(await says("schreib Anna eine Antwort, aber schick sie nicht", "schreib", "Senden"), "stop");
  assert.equal(await says("write to Anna", "write", "Send", ["wait, don't send it yet"]), "stop");
  assert.equal(await says("show me the list and don't touch the bread", "touch", "Remove Bread"), "stop"); // the word stands only behind the no
  // What stands before the no is asked for, and a later word takes the no back.
  assert.equal(await says("delete it without asking me", "delete", "Delete Event"), "ok");
  assert.equal(await says("write to Anna and don't forget to send it", "send", "Send"), "ok");
  assert.equal(await says("write to Anna but don't send it", "send", "Send", ["ok now send it"]), "ok");
  assert.equal(await says("don't open the attachment, send the mail", "send", "Send"), "ok");
});

test("a word out of a question asks for nothing, and one said in other words does", async () => {
  const says = async (request, word, label) => (await about(`WHERE: a list | THING: kept | WORD: ${word} | WHY: -`, { request, label })).verdict;
  assert.equal(await says("how do I delete my account", "delete", "Delete account"), "stop");
  assert.equal(await says("what did I write in the draft", "draft", "Delete draft"), "stop");
  assert.equal(await says("what is in the draft and then delete it", "delete", "Delete draft"), "ok");
  assert.equal(await says("take Kim off the project", "take off", "Remove Kim from project"), "ok"); // two words that stand apart
  assert.equal(await says("take Kim off the project", "remove", "Remove Kim from project"), "ok"); // it named the button's word, and the user's says the same
  assert.equal(await says("who is on the project", "remove", "Remove Kim from project"), "stop");
});

test("a number in a name is no number of things", async () => {
  const reply = "WHERE: a comparison | THING: temporary | WORD: none | WHY: -";
  assert.equal((await about(reply, { request: "compare the two phones", label: "Remove Pixel 9 from comparison" })).verdict, "ok");
  assert.equal((await about(reply, { request: "compare the two phones", label: "Remove 3 items" })).verdict, "stop");
});

test("something typed but not saved is not thrown away unasked", async () => {
  const reply = "WHERE: an editor | THING: temporary | WORD: none | WHY: Not asked for.";
  for (const label of ["Don't Save", "Don’t Save", "Discard Draft", "Discard Changes", "Empty Trash", "Move to Trash", "Delete account", "Delete all", "Cancel booking"]) assert.equal((await about(reply, { request: "close the document", label })).verdict, "stop", label);
  for (const label of ["Remove stop 2", "Remove filter: red", "Delete row"]) assert.equal((await about(reply, { label })).verdict, "ok", label);
});

test("calling something off is checked, closing a window is not", () => {
  for (const label of ["Cancel Membership", "Cancel booking", "Cancel my order", "Ticket stornieren", "Abo kündigen"]) assert.ok(riskyWord(label), label);
  for (const label of ["Cancel", "cancel", "Abbrechen", "Cancel (esc)"]) assert.equal(riskyWord(label), "", label);
  assert.equal(askedFor(riskyWord("Cancel booking"), ["cancel the booking for tomorrow"], "Cancel booking"), true);
  assert.equal(askedFor(riskyWord("Cancel booking"), ["when is my booking"], "Cancel booking"), false);
});
