"use strict";

// Streaming completions for the live loop, with no SDKs: any OpenAI-compatible
// chat endpoint (OpenAI, OpenRouter, DeepSeek, Groq, Ollama, LM Studio, vLLM)
// or Anthropic's Messages API. Yields { text } deltas as they arrive.

const { AGENTS, createAgentModel } = require("./agents");

const PRESETS = Object.fromEntries(require("./providers.json").map(entry => [entry.id, entry]));
const agent = name => Object.hasOwn(AGENTS, name);

// "openrouter:anthropic/claude-haiku-5.5" -> { provider, model }
function parseModelSpec(spec) {
  const text = String(spec || "").trim();
  const index = text.indexOf(":");
  if (index <= 0) throw new Error(`Use provider:model, for example openrouter:anthropic/claude-haiku-5.5 (got "${text}").`);
  const provider = text.slice(0, index).toLowerCase();
  const model = text.slice(index + 1).trim();
  if (!model && !agent(provider)) throw new Error("Enter the model ID from the selected provider.");
  if (!Object.hasOwn(PRESETS, provider) && !agent(provider) && provider !== "custom") throw new Error(`Unknown provider "${provider}". Use ${[...Object.keys(AGENTS), ...Object.keys(PRESETS)].join(", ")} or custom.`);
  return { provider, model };
}

async function* readOpenAiSse(response, signal) {
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  try {
    for (;;) {
      if (signal?.aborted) return;
      const { value, done } = await reader.read();
      if (done) return;
      buffer += decoder.decode(value, { stream: true });
      let index;
      while ((index = buffer.indexOf("\n")) >= 0) {
        const line = buffer.slice(0, index).trim();
        buffer = buffer.slice(index + 1);
        if (!line.startsWith("data:")) continue;
        const data = line.slice(5).trim();
        if (!data || data === "[DONE]") continue;
        let event;
        try { event = JSON.parse(data); } catch { continue; }
        if (event.error) throw new Error(String(event.error.message || event.error));
        const text = event.choices?.[0]?.delta?.content;
        if (typeof text === "string" && text) yield { text };
        if (event.type === "response.output_text.delta" && typeof event.delta === "string") yield { text: event.delta };
        if (event.type === "response.failed") throw new Error(event.response?.error?.message || "The model stopped before answering.");
        // Anthropic Messages stream
        if (event.type === "content_block_delta" && event.delta?.type === "text_delta") yield { text: event.delta.text };
      }
    }
  } finally {
    try { await reader.cancel(); } catch { /* closed */ }
  }
}

function toAnthropic(messages) {
  const system = messages.filter((message) => message.role === "system").map((message) => message.content).join("\n\n");
  const converted = messages.filter((message) => message.role !== "system").map((message) => ({
    role: message.role,
    content: typeof message.content === "string" ? message.content : message.content.map((part) => {
      if (part.type === "text") return { type: "text", text: part.text };
      const match = /^data:([^;]+);base64,(.*)$/.exec(part.image_url?.url || "");
      return match ? { type: "image", source: { type: "base64", media_type: match[1], data: match[2] } } : { type: "text", text: "" };
    }),
  }));
  return { system, messages: converted };
}

// Live control answers from what it sees; Claude models that think by default
// are asked not to, where they allow it. Null: leave the request as it is.
function withoutThinking(model) {
  if (/^claude-sonnet-5-5/.test(model)) return { type: "between_tools" };
  return /^claude-(haiku-5-5|sonnet-5(?!-5)|opus-5(?!-5))/.test(model) ? { type: "disabled" } : null;
}

function createModel({ spec, apiKey = "", baseUrl = "", fetchImpl = globalThis.fetch, reasoning = "", useEnv = true } = {}) {
  const { provider, model } = parseModelSpec(spec);
  if (agent(provider)) return createAgentModel({ id: provider, model, effort: reasoning });
  const preset = PRESETS[provider] || {};
  const url = baseUrl || preset.url;
  if (!url) throw new Error("custom needs --base-url.");
  const fromEnv = useEnv && (preset.keyEnv || provider === "custom");
  const key = apiKey || (fromEnv && ((preset.keyEnv && process.env[preset.keyEnv]) || process.env.GLIDE_API_KEY)) || "";
  if (!key && preset.keyEnv) throw new Error(`Set ${preset.keyEnv} (or GLIDE_API_KEY) for ${provider}.`);

  async function* stream({ messages, maxTokens = 700, signal } = {}) {
    let headers = { "Content-Type": "application/json", Accept: "text/event-stream" };
    let body;
    if (provider === "anthropic") {
      headers = { ...headers, "x-api-key": key, "anthropic-version": "2023-06-01" };
      // Newer Claude models reject temperature; their default is fine here.
      body = { model, max_tokens: maxTokens, stream: true, ...toAnthropic(messages) };
      const quiet = withoutThinking(model);
      if (quiet) body.thinking = quiet;
    } else if (provider === "xai") {
      headers.Authorization = "Bearer " + key;
      const input = messages.map(({ role, content }) => ({
        role, content: typeof content === "string" ? content : content.map(part => part.type === "image_url"
          ? { type: "input_image", image_url: part.image_url.url }
          : { type: role === "assistant" ? "output_text" : "input_text", text: part.text }),
      }));
      body = { model, input, stream: true, store: false, max_output_tokens: maxTokens };
    } else {
      if (key) headers.Authorization = `Bearer ${key}`;
      body = { model, messages, stream: true, max_tokens: maxTokens, temperature: 0.2 };
      if (provider === "deepseek") body.thinking = { type: "disabled" };
      if (provider === "openrouter") { body.reasoning = { effort: "none", exclude: true }; body.provider = { sort: "latency" }; }
      if (provider === "openai" && /^(gpt-[5-9]|o[1-9])/.test(model)) {
        delete body.temperature;
        delete body.max_tokens;
        body.max_completion_tokens = maxTokens;
        if (reasoning) body.reasoning_effort = reasoning;
      }
    }
    const response = await fetchImpl(url, { method: "POST", headers, body: JSON.stringify(body), signal, redirect: "error" });
    if (!response.ok) {
      const detail = await response.text().catch(() => "");
      // The loop tells a passing problem (asked again) from a lasting one by the status.
      const wait = Number(response.headers.get("retry-after"));
      throw Object.assign(new Error(`${provider} request failed (${response.status}). ${detail.replace(/\s+/g, " ").slice(0, 300)}`), { status: response.status, ...(wait > 0 ? { retryAfterMs: wait * 1000 } : {}) });
    }
    yield* readOpenAiSse(response, signal);
  }

  // Opens the connection ahead of the first request. Sends no key and no content.
  async function warm() {
    try { await fetchImpl(new URL(url).origin, { method: "HEAD", signal: AbortSignal.timeout(4000) }); } catch { /* the first request opens it */ }
  }

  return { stream, warm, provider, model };
}

module.exports = { createModel, parseModelSpec, withoutThinking, PRESETS };
