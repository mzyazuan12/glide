// The Voice page: who writes down what you say, and whether Glide answers aloud.

import AVFoundation
import SwiftUI

struct VoiceSettings: View {
  @State private var language = Settings.language
  @State private var languages: [String] = []
  @State private var hearing = Settings.hearing
  @State private var voice = Settings.voice
  @ObservedObject var panel: Panel
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 8) {
        VoiceMode(panel: panel, keys: panel.keys)
        Hint("In voice mode every sentence the microphone picks up goes to your AI as words, and it leaves out what was not said to it. What this Mac plays, and calls in other apps, are left out before that.").padding(.horizontal, 14)
      }
      Box(title: "What you say") {
        Row(name: "I speak") { Pick(all: [("", "This Mac’s language")] + languages.map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }, value: $language, line: 1) }
        Rule()
        Row(name: "Written down by") { Pick(all: [("", "This Mac")] + Service.ears.map { ($0.id, $0.name) }, value: $hearing, line: 1) }
        if !hearing.isEmpty { ServiceKey(id: hearing, ears: true).id("ears " + hearing).padding(.horizontal, 14).padding(.bottom, 12) }
        if QuickEars.possible { Rule(); QuickEarsRow() }
        Hint(hearing.isEmpty ? "Free and offline. The sound never leaves this Mac." : "Each sentence goes to \(hearing == Service.own ? "that address" : Service.name(hearing)), with your names as hints. Without an answer in time, this Mac’s own words are used.").padding(.horizontal, 14).padding(.bottom, 12)
      }
      Box(title: "What Glide says") {
        Row(name: "Answers aloud with") { Pick(all: [("", "Nothing"), ("mac", "This Mac’s voice")] + Service.voices.map { ($0.id, $0.name) }, value: $voice, line: 2) }
        if !voice.isEmpty { ServiceKey(id: voice, ears: false).id("voice " + voice).padding(.horizontal, 14).padding(.bottom, 12) }
        Hint(voice.isEmpty ? "With a voice, Glide answers aloud when you talk to it." : "What you ask aloud is answered aloud. Your shortcut silences it.").padding(.horizontal, 14).padding(.bottom, 12)
      }
    }
    .onChange(of: language) { Settings.language = $0; NotificationCenter.default.post(name: .languageChanged, object: nil) }
    .onChange(of: hearing) { Settings.hearing = $0 }
    .onChange(of: voice) { Voice.shared.hush(); Settings.voice = $0 }
    .task { languages = await Ears.languages() }
  }
}

// Parakeet: a download once, then twice as quick.
private struct QuickEarsRow: View {
  @ObservedObject private var ears = QuickEars.shared
  @State private var on = Settings.quick
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Quick ears").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first)
          Text(line).font(.system(size: 11.5)).foregroundStyle(Color.second).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        switch ears.state {
        case .none, .failed: Button("Get it") { ears.fetch(); on = true }.buttonStyle(Push(small: true))
        case .loading(let part): Text("\(Int(part * 100)) %").font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(Color.first)
        case .preparing: ProgressView().controlSize(.small)
        case .ready: Button("Remove") { ears.remove(); on = false }.buttonStyle(Push(small: true))
        }
      }
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }
  private var line: String {
    switch ears.state {
    case .none: return "NVIDIA’s Parakeet hears you about twice as fast. Free, on this Mac only, English. \(QuickEars.megabytes) MB."
    case .loading: return "Downloading once from Hugging Face…"
    case .preparing: return "Getting it ready for this Mac, about half a minute…"
    case .ready: return QuickEars.speaks ? "NVIDIA’s Parakeet hears you. It uses memory only while you talk." : "It only knows English, so Apple’s recogniser hears you."
    case .failed(let why): return why
    }
  }
}

// The key, what else the service needs, and a button to try it.
private struct ServiceKey: View {
  let id: String, ears: Bool
  @State private var key = ""
  @State private var saved = false
  @State private var temporary = false
  @State private var address = ""
  @State private var model = ""
  @State private var chosen = ""
  @State private var region = Settings.own("azure region")
  @State private var busy = false
  @State private var result: (ok: Bool, text: String)?
  private var kind: String { ears ? "ears" : "voice" }
  private var modelKey: String { id == Service.own ? kind + " model" : kind + " " + id + " model" }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if id == Service.own {
        Entry("Address, like http://localhost:8000/v1", text: $address)
        Entry(ears ? "Model, like whisper-1" : "Model, like kokoro", text: $model)
      }
      if id == "openrouter" || (!ears && id == "groq") {
        Entry(ears ? "Model · openai/whisper-1" : id == "groq" ? "Model · canopylabs/orpheus-v1-english" : "Model · fish-audio/s3-pro", text: $model)
      }
      if id == "azure" { Entry("Azure region, for example eastus", text: $region) }
      if id != "mac" {
        HStack(spacing: 8) {
          Entry(temporary ? "In memory until Glide fully quits" : saved ? "Saved. Paste a new one to replace it" : id == Service.own ? "Key, if it needs one" : "Paste your key", text: $key, secret: true).onSubmit(keep)
          if !key.isEmpty { Button("Save", action: keep).buttonStyle(Push(small: true)) } else if !saved, let page = (Service.ears + Service.voices).first(where: { $0.id == id })?.page, let url = URL(string: page), !page.isEmpty { Button("Get a key") { NSWorkspace.shared.open(url) }.buttonStyle(Push(small: true)) }
        }
        if !key.isEmpty {
          Button("Use for session") { save(sessionOnly: true) }.buttonStyle(Push(small: true))
        } else if saved && !temporary {
          Hint("Try it may ask to unlock a saved key.")
        }
        if !ears { Entry(id == Service.own ? "Voice" : id == "openrouter" ? "Fish voice ID, or leave it empty" : id == "groq" ? "Voice · hannah" : "Voice ID, or leave it empty for the default", text: $chosen) }
      }
      HStack(spacing: 10) {
        Button(busy ? "Trying…" : "Try it", action: attempt).buttonStyle(Push(small: true)).disabled(busy || (id == Service.own ? address.isEmpty : id != "mac" && !saved && key.isEmpty))
        if let result { Text(result.text).font(.system(size: 12)).foregroundStyle(result.ok ? Color.first : Color.alarm).fixedSize(horizontal: false, vertical: true) }
      }
    }
    .onAppear { temporary = Credentials.login.sessionOnly("speech " + id); saved = id != "mac" && (testing != nil || Settings.hasSavedKey("speech " + id)); address = Settings.own(kind + " address"); model = Settings.own(modelKey); chosen = Settings.own("voice \(id)") }
    .onChange(of: address) { Settings.own(kind + " address", $0) }
    .onChange(of: model) { Settings.own(modelKey, $0); result = nil }
    .onChange(of: region) { Settings.own("azure region", $0); result = nil }
    .onChange(of: chosen) { result = nil; if !ears { Settings.own("voice \(id)", $0) } }
  }

  private func keep() { save(sessionOnly: false) }
  private func save(sessionOnly: Bool) {
    let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard testing != nil || Credentials.login.save(text, for: "speech " + id, sessionOnly: sessionOnly) else {
      result = (false, "The key could not be saved on this Mac. Choose Use for session to go on.")
      return
    }
    key = ""
    temporary = sessionOnly
    saved = true
    result = nil
  }

  private func attempt() {
    keep()
    guard key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if id != "mac", saved, testing == nil { Credentials.login.retry("speech " + id) }
    busy = true
    result = nil
    let show = { (ok: Bool, text: String) in withAnimation { busy = false; result = (ok, text) } }
    if ears {
      Task { @MainActor in
        do {
          let sound = try await ServiceKey.sample()
          let sent = Date(), words = try await Hearing.words(id, sound, names: [], within: 12)
          show(!words.isEmpty, words.isEmpty ? "It answered, but heard nothing." : "It works: “\(words)” in \(String(format: "%.1f", Date().timeIntervalSince(sent))) s")
        } catch { show(false, error.localizedDescription) }
      }
    } else {
      Voice.shared.say("Hi, this is how I sound.", with: id, failed: { show(false, $0) }, done: { show(true, $0 > 0 ? "It works. First sound after \(String(format: "%.1f", $0)) s" : "That is this Mac's voice.") })
    }
  }

  // A sentence spoken by this Mac, so that trying needs no microphone.
  @MainActor private static var speaker: AVSpeechSynthesizer?
  @MainActor private static func sample() async throws -> Data {
    let mac = AVSpeechSynthesizer(), words = AVSpeechUtterance(string: "Open Mail and write to Sam.")
    words.voice = AVSpeechSynthesisVoice(language: "en-US")
    speaker = mac
    defer { speaker = nil }
    var samples: [Int16] = [], rate = 22050, over = false
    return try await withCheckedThrowingContinuation { done in
      mac.write(words) { buffer in
        guard !over, let buffer = buffer as? AVAudioPCMBuffer else { return }
        if buffer.frameLength == 0 { over = true; if samples.isEmpty { done.resume(throwing: Problem("This Mac could not speak the test sentence.")) } else { done.resume(returning: Hearing.wav(samples, rate: rate)) }; return }
        rate = Int(buffer.format.sampleRate)
        if let data = buffer.int16ChannelData?[0] { for index in 0..<Int(buffer.frameLength) { samples.append(data[index * buffer.stride]) } } else if let data = buffer.floatChannelData?[0] { for index in 0..<Int(buffer.frameLength) { samples.append(Int16(max(-1, min(1, data[index * buffer.stride])) * 32767)) } }
      }
    }
  }
}
