// Settings › Voice: who writes down what you say, and whether Glide answers aloud.

import AVFoundation
import SwiftUI

struct VoiceSettings: View {
  @State private var language = Settings.language
  @State private var languages: [String] = []
  @State private var hearing = Settings.hearing
  @State private var voice = Settings.voice
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      part("What you say") {
        row("I speak") { Picker("", selection: $language) { Text("The language of this Mac").tag(""); ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) } }.labelsHidden().frame(maxWidth: 230) }
        row("Written down by") { Picker("", selection: $hearing) { Text("This Mac").tag(""); Divider(); ForEach(Service.ears) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize() }
        if hearing.isEmpty { hint("Free and offline. The sound never leaves this Mac.") } else {
          ServiceKey(id: hearing, ears: true).id("ears " + hearing)
          hint("Each sentence you say goes to \(hearing == Service.own ? "that address" : Service.name(hearing)), with vocabulary hints when supported. If no answer comes in time, this Mac's own words are used.")
        }
      }
      part("What Glide says") {
        row("Answers aloud with") { Picker("", selection: $voice) { Text("Nothing").tag(""); Text("This Mac's voice").tag("mac"); Divider(); ForEach(Service.voices) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize() }
        if voice == "mac" { ServiceKey(id: voice, ears: false).id("voice mac") } else if !voice.isEmpty { ServiceKey(id: voice, ears: false).id("voice " + voice) }
        hint(voice.isEmpty ? "Pick a voice, and Glide answers aloud when you talk to it." : "Spoken requests get spoken replies. Cloud voices receive the reply text. Press the shortcut to silence Glide.")
      }
    }
    .onChange(of: language) { Settings.language = $0 }
    .onChange(of: hearing) { Settings.hearing = $0 }
    .onChange(of: voice) { Voice.shared.hush(); Settings.voice = $0 }
    .task { languages = await Ears.languages() }
  }
  private func part<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary); Card { VStack(alignment: .leading, spacing: 11, content: content) } }.padding(.bottom, 20)
  }
  private func row<Control: View>(_ name: String, @ViewBuilder _ control: () -> Control) -> some View { HStack { Text(name).font(.system(size: 13.5)); Spacer(); control() }.frame(minHeight: 24) }
  private func hint(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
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
  @State private var format = Settings.own("router format") == "pcm" ? "pcm" : "mp3"
  @State private var busy = false
  @State private var result: (ok: Bool, text: String)?
  private var kind: String { ears ? "ears" : "voice" }
  private var modelKey: String { id == Service.own ? kind + " model" : kind + " " + id + " model" }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if id == Service.own {
        TextField("Address, like http://localhost:8000/v1", text: $address).line()
        TextField(ears ? "Model, like whisper-1" : "Model, like kokoro", text: $model).line()
      }
      if id == "openrouter" || (!ears && id == "groq") {
        TextField(ears ? "Model · openai/whisper-1" : id == "groq" ? "Model · canopylabs/orpheus-v1-english" : "Model · elevenlabs/eleven-v3", text: $model).line()
        if !ears && id == "openrouter" {
          Picker("Output", selection: $format) {
            Text("MP3").tag("mp3")
            Text("PCM · 24 kHz").tag("pcm")
          }.pickerStyle(.segmented)
        }
      }
      if id == "azure" { TextField("Azure region, for example eastus", text: $region).line() }
      if id != "mac" {
        HStack(spacing: 8) {
          SecureField(temporary ? "In memory until Glide fully quits" : saved ? "Saved. Paste a new one to replace it" : id == Service.own ? "Key, if it needs one" : "Paste your key", text: $key).line().onSubmit(keep)
          if !key.isEmpty { Button("Save", action: keep).buttonStyle(Push(small: true)) } else if !saved, let page = (Service.ears + Service.voices).first(where: { $0.id == id })?.page, let url = URL(string: page), !page.isEmpty { Button("Get a key") { NSWorkspace.shared.open(url) }.buttonStyle(Push(small: true)) }
        }
        if !key.isEmpty {
          Button("Use for session") { save(sessionOnly: true) }.buttonStyle(Push(small: true))
        } else if saved && !temporary {
          Text("Try it may ask to unlock a saved key.").font(.caption).foregroundStyle(.secondary)
        }
        if !ears { TextField(id == Service.own ? "Voice" : id == "openrouter" ? "Voice for this model · george" : id == "groq" ? "Voice · hannah" : "Voice ID, or leave it empty for the default", text: $chosen).line() }
      }
      HStack(spacing: 10) {
        Button(busy ? "Trying…" : "Try it", action: attempt).buttonStyle(Push(small: true)).disabled(busy || (id == Service.own ? address.isEmpty : id != "mac" && !saved && key.isEmpty))
        if let result { Text(result.text).font(.system(size: 12)).foregroundStyle(result.ok ? Color.primary : Color.red).fixedSize(horizontal: false, vertical: true) }
      }
    }
    .onAppear { temporary = Credentials.login.sessionOnly("speech " + id); saved = id != "mac" && (testing != nil || Settings.hasSavedKey("speech " + id)); address = Settings.own(kind + " address"); model = Settings.own(modelKey); chosen = Settings.own("voice \(id)") }
    .onChange(of: address) { Settings.own(kind + " address", $0) }
    .onChange(of: model) { Settings.own(modelKey, $0); result = nil }
    .onChange(of: format) { Settings.own("router format", $0); result = nil }
    .onChange(of: region) { Settings.own("azure region", $0); result = nil }
    .onChange(of: chosen) { result = nil; if !ears { Settings.own("voice \(id)", $0) } }
  }

  private func keep() { save(sessionOnly: false) }
  private func save(sessionOnly: Bool) {
    let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard testing != nil || Credentials.login.save(text, for: "speech " + id, sessionOnly: sessionOnly) else {
      result = (false, "Couldn’t save to Keychain. Choose Use for session to continue.")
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
