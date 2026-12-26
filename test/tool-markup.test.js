"use strict";
// Some models write their commands as the tool calls they were trained on. The first samples are what DeepSeek Flash really wrote.
const test = require("node:test");
const assert = require("node:assert/strict");
const { LineStream } = require("../src/line-stream");
const { parseLine } = require("../src/grammar");

const D = "｜｜DSML｜｜";
// The same whichever way the answer is cut into pieces.
const lines = (text) => {
  const whole = new LineStream(), one = [...whole.push(text), ...whole.flush()];
  const slow = new LineStream(), many = [...text].flatMap((letter) => slow.push(letter));
  assert.deepEqual([...many, ...slow.flush()], one);
  return one.filter((line) => line.trim());
};

test("a tool call is the command it names, whatever its tags are called", () => {
  assert.deepEqual(lines(`<${D} calls>\n<${D} invoke name="run">\n<${D} parameter name="command" string="true">cd ~/Downloads/"Autumn term" && ls -la</${D} parameter>\n</${D} invoke>\n</${D} calls>`), ['run cd ~/Downloads/"Autumn term" && ls -la']);
  assert.deepEqual(lines(`<${D} calls>\n<${D} invoke name="click">\n<${D} parameter name="x" string="false">640</${D} parameter>\n<${D} parameter name="y" string="false">300</${D} parameter>\n</${D} invoke>\n<${D} invoke name="look">\n</${D} invoke>\n</${D} calls>`).map((line) => parseLine(line)).map(({ op, kind, point }) => [op || kind, point]), [["click", { x: 640, y: 300 }], ["look", undefined]]);
  assert.deepEqual(lines('<function_calls>\n<invoke name="text">\n<parameter name="text">Hello <b>you</b>\nand you</parameter>\n</invoke>\n</function_calls>\nlook'), ["text Hello <b>you</b>\nand you", "look"]);
  assert.deepEqual(lines('<x:invoke name="key"><x:parameter name="keys">cmd+s</x:parameter></x:invoke>'), ["key cmd+s"]);
  assert.deepEqual(lines('<tool_call>\n{"name": "key", "arguments": {"keys": "cmd+s"}}\n</tool_call>'), ["key cmd+s"]);
});

test("a tool that is no command holds commands", () => {
  assert.deepEqual(lines('<invoke name="act"><parameter name="commands">click 640,300\nlook</parameter></invoke>'), ["click 640,300", "look"]);
  for (const line of ['<parameter name="command">look</parameter name="command">', "<command>look</command>", '<invoke name="act">look', `<${D} calls>\nlook\n</${D} calls>`]) assert.deepEqual(lines(line), ["look"], line);
});

test("what is left of the wrapping is no part of a command", () => {
  assert.deepEqual(lines(`note Rope 3 pcs\nread</${D} calls>`), ["note Rope 3 pcs", "read"]);
  assert.deepEqual(lines(`<${D} invoke name="read</${D} parameter>\n</${D} invoke>`), ["read"]);
  assert.deepEqual(lines(`run ls ~/Desktop 2>/dev/null</${D} parameter>\n</${D} invoke>`), ["run ls ~/Desktop 2>/dev/null"]);
  assert.deepEqual(lines("look</parameter>"), ["look"]);
});

test("an answer cut off in the middle of a tool call is not half a command", () => {
  assert.deepEqual(lines(`look\n<${D} invoke name="run">\n<${D} parameter name="command">rm -r ~/Desktop/old`), ["look"]);
  assert.deepEqual(lines(`<${D} calls>\n<${D} invo`), []);
});

test("what else a call says about a command is no part of the command", () => {
  const call = (name, ...given) => `<invoke name="${name}">${given.map(([key, value]) => `<parameter name="${key}">${value}</parameter>`).join("\n")}</invoke>`;
  assert.deepEqual(lines(call("run", ["command", "ls"], ["description", "List files"])), ["run ls"]);
  assert.deepEqual(lines(call("run", ["description", "List files"], ["command", "ls"], ["timeout", "5000"])), ["run ls"]);
  assert.deepEqual(lines(call("text", ["value", "Dear Tom"], ["reason", "the greeting"])), ["text Dear Tom"]);
  assert.deepEqual(lines(call("run", ["bash", "ls"], ["why", "to see"])), ["run ls"]); // a name nobody knows: the first one
  assert.deepEqual(lines('{"name": "run", "arguments": {"description": "List files", "command": "ls"}}'), ["run ls"]);
  assert.deepEqual(lines(call("drag", ["from", "10,20"], ["to", "30,40"])), ["drag 10,20 30,40"]);
});

test("a reply that ends within a call says so", () => {
  const ends = (text) => { const stream = new LineStream(); stream.push(text); return stream.unfinished; };
  for (const text of ["click 6", '<invoke name="run">\n<parameter name="command">text Dear', '<invoke name="hold"><parameter name="key">w</parameter>\n', "<invo"]) assert.equal(ends(text), true, text);
  for (const text of ["", "look\n", "look\n  ", '<invoke name="look"></invoke>\n', "<think>\nit may"]) assert.equal(ends(text), false, text);
});

test("tags the user wants typed stay as they are", () => {
  for (const line of ["text <b>look</b>", "text a</parameter>", 'text <invoke name="run">', 'run echo "<command>x</command>"', "<b>look</b>", 'text {"name": "key"}', '{"name": "Anna", "age": 3}']) assert.deepEqual(lines(line), [line]);
});
