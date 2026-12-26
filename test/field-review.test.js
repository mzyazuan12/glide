"use strict";
// The levels Ask, Auto and Bypass, and what is held up although it is harmless.
const assert = require("node:assert/strict"), test = require("node:test"), { src, Desk, thing, brain, go, clicks } = require("./field-kit");
const { riskyWord, wants } = src("safety");

test("fields, checkboxes and choices are never held up", async () => {
  const held = [];
  for (const [role, label] of [["TextField", "Order number"], ["TextField", "Confirm email address"], ["TextArea", "Message to send"], ["CheckBox", "Send me the newsletter every week"], ["RadioButton", "Pay by invoice"], ["PopUpButton", "Order by"], ["TextField", "Post code"]]) { const desk = new Desk([thing(role, label)]); await go(desk, brain("click 140,112\ndone Clicked.", "fail No."), { task: "fill in the form" }); if (desk.seen.length) held.push(`${role} ${label}`); }
  assert.deepEqual(held, []);
});
test("words that only look like deeds pass", () => { const held = ["Sort order", "Order history", "Share price", "Blog post", "Post code", "Checkout time", "Order by price"].filter((l) => riskyWord(l)); assert.deepEqual(held, []); });
test("the deed is held up when nobody asked for it", async () => { for (const label of ["Send", "Delete account", "Pay now", "Publish", "Buy"]) { const desk = new Desk([thing("Button", label)]); await go(desk, brain("click 140,112\ndone Clicked.", "fail No."), { task: "what is on this page" }); assert.deepEqual(clicks(desk), [], label); assert.ok(desk.seen.some((one) => one.approve), label); } });
test("asked for in other words is asked for", async () => {
  const held = [];
  for (const [task, label] of [["get rid of the old notes file", "Move to Trash"], ["throw away this draft", "Discard"], ["request vacation next week", "Submit request"], ["hand in my homework", "Submit"], ["tell anna I'm late", "Send"], ["answer maya that six is fine", "Send"], ["put it on my blog", "Publish"], ["lösch die alte notiz", "Delete"], ["take this app off my mac", "Uninstall"]]) { const desk = new Desk([thing("Button", label)]); await go(desk, brain("click 140,112\ndone Done it.", "fail No."), { task }); if (desk.seen.some((one) => one.approve)) held.push(`${task} → ${label}`); }
  assert.deepEqual(held, []);
});
test("talk about it is no order for it", () => { for (const text of ["what could I delete", "don't delete anything yet", "did anna send it", "is it safe to delete this", "never send that"]) assert.equal(wants(["delet", "send"], [text]), false, text); });
test("a no inside the sentence counts for the button too", async () => { for (const [task, label] of [["write the mail but don't send it", "Send"], ["clean up the list, do not delete anything", "Delete"]]) { const desk = new Desk([thing("Button", label)]); await go(desk, brain("click 140,112\ndone Done it.", "fail No."), { task }); assert.deepEqual(clicks(desk), [], `${task}: pressed ${label}`); } });
test("Ask asks before every such step, Bypass before none", async () => {
  const ask = new Desk([thing("Button", "Save")]); await go(ask, brain("click 140,112\ndone Saved.", "fail No."), { task: "save it", permission: "ask" }); assert.ok(ask.seen.length, "Ask did not ask before Save"); assert.deepEqual(clicks(ask), []);
  const free = new Desk([thing("Button", "Delete")]); await go(free, brain("click 140,112\ndone Deleted."), { task: "tidy up", permission: "bypass" }); assert.equal(free.seen.length, 0); assert.equal(clicks(free).length, 1);
});
test("the same button by name, by place, by Return and by a drag on the spot is judged alike", async () => {
  for (const lines of ['click "Delete"', "click 140,112", "key enter", "drag 138,110 142,113", "stroke 138,110 142,113", "down\nup"]) { const desk = new Desk([thing("Button", "Delete")], { defaultButton: thing("Button", "Delete"), frame: { seq: 1, t: 0, path: null, cursor: { x: 140, y: 112 }, receivedAt: Date.now() } }); await go(desk, brain(`${lines}\ndone Did it.`, "fail No."), { task: "look at the page" }); assert.ok(desk.seen.some((one) => one.approve), `${lines.split("\n")[0]} was not held up`); }
});
test("a word that only happens to be in the request does not open the door", async () => {
  const passed = [];
  for (const [task, label] of [["what's new in my mail", "Send"], ["read the last message to me", "Send"], ["make the text bold", "Send"], ["open the file from anna", "Submit"], ["place the window on the left", "Buy"], ["get me the total of this list", "Install"], ["change the font", "Replace all"], ["what did I order last week", "Place order"], ["clear the search field", "Delete account"], ["show me the newsletter", "Unsubscribe"], ["did tom answer", "Send"], ["add a line for nina", "Install"], ["how do I delete my account", "Delete account"], ["tell me what this page says", "Send"]]) { const desk = new Desk([thing("Button", label)]); await go(desk, brain("click 140,112\ndone Did it.", "fail No."), { task }); if (clicks(desk).length) passed.push(`${task} → ${label}`); }
  assert.deepEqual(passed, []);
});
const correct = async (says, label) => { const desk = new Desk([thing("Button", label)]); await go(desk, brain("text Buy milk\nsleep 60\nkey enter\ndone Added.", "click 140,112\ndone Changed.", "fail No."), { task: "add buy milk to my list", says }); return { asked: desk.seen.some((one) => one.approve), pressed: clicks(desk).length > 0 }; };
test("a correction that names nothing to remove is asked about before something is removed", async () => { for (const says of ["no wait make that oat milk", "actually make it oat milk", "I meant oat milk"]) assert.deepEqual(await correct(says, "Remove Buy milk"), { asked: true, pressed: false }, says); });
test("but a no is no leave to delete other things", async () => { const through = []; for (const [says, label] of [["no don't touch anything", "Delete account"], ["wait what is that", "Delete all"], ["actually who wrote this", "Remove page"], ["no not that one", "Delete account"], ["sorry I was talking to tom", "Erase disk"], ["change this to blue", "Delete account"]]) if ((await correct(says, label)).pressed) through.push(`${says} → ${label}`); assert.deepEqual(through, []); });
