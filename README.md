# L00P//TH13F

**Sample anything you hear.** Mac-App nach dem Vorbild von true//loop, aber nicht auf den Browser beschränkt:
L00P//TH13F greift den Ton **jeder App** ab (Chrome, Safari, Spotify, VLC …), hält ständig die letzten
5 Minuten im **Retro-Buffer** und schneidet daraus auf Knopfdruck einen taktgenauen Loop – mit
erkanntem Tempo, Downbeat und Tonart. Raus geht's per Drag & Drop direkt ins DAW.

## Workflow

1. Quelle wählen (oben rechts) → **ACTIVE** einschalten, irgendwas abspielen.
2. **GRAB** holt die letzten 15 s / 30 s / 60 s / 2 min – auch nachträglich. Tempo, Raster, Downbeat und Tonart werden erkannt.
3. Loop ziehen (Takte, mit ⌥ Schläge), 1–16 Takte, **RANDOMIZE LOOP** würfelt eine neue Stelle.
4. **PLAY** – neue Loops werden exakt an der Loopgrenze getauscht.
5. **WAV ziehen** ins DAW oder **MERKEN** (⌘S) in die Bibliothek – immer mit allen Effekten, Warp und Key-Lock gerendert.

### Funktionen

| Bereich | Was es kann |
|---|---|
| **Clear** | CLEAR verwirft Clip + Loop (⌘Z holt ihn zurück), Mülleimer im Retro-Buffer leert den Puffer |
| **Stutter** | 1/4 · 1/8 · 1/16 · 1/32 gedrückt halten (oder Tasten 1–4). RAMP = wird schneller, DROP = Tonhöhe fällt. Beim Loslassen exakt wieder im Takt |
| **Stems** | FULL · DRUMS · BASS · VOCALS · OTHER über der Wellenform. **KI**: HTDemucs v4 lokal (demucs.cpp, BLAS über Accelerate, ein Thread pro 7,8-s-Block); das Modell (84 MB) lädt die App beim ersten Mal aus dem Release `models` und prüft die SHA-256. **LIGHT**: sofortige DSP-Trennung (HPSS + Mitte/Seite) als Rückfall |
| **SLICER** | 8/16 Slices, pro Slice: anderer Slice, rückwärts, Ratchet ×2/×4, Gate, stumm. Würfeln von mild bis wild. Klickfrei durch 2,5-ms-Mikro-Fades nur an echten Sprüngen |
| **SAMPLER** | 16 Pads = 16 Slices, 16-Step-Sequencer mit Swing, Modi Rhythm / Melody / Chords (Dreiklänge der erkannten Tonart), Velocity, Länge, Pad/Loop-Mix, Würfel. **MIDI-Clip** per Drag & Drop (Rhythm: Drum-Rack ab C1) |
| **FX** | Filter (LP/BP/HP, TPT-SVF) → Drive → Chorus → Phaser → Delay (tempo-synchron, Ping-Pong) → Reverb. Jedes Modul würfelbar, „Roll the dice“ für alle |
| **Warp · Key-Lock** | Loop auf Projekttempo strecken und/oder in die Projekttonart transponieren – unabhängig voneinander (AVAudioUnitTimePitch, live und beim Export) |
| **Ableton Link** | LINK oben: Tempo folgt der Session, die Loop-Eins sitzt auf der Takt-Eins. Zahl = verbundene Apps |
| **LIBRARY** | `~/Music/L00P TH13F`, Suche nach Name/Quelle/BPM/Tonart/Tag, Vorhören, Tags, Ziehen ins DAW, zurückladen, Papierkorb |
| **MIDI** | MIDI-Learn für 22 Ziele (Grab, Play, Stutter halten, Würfel, alle FX-Mixe, Cutoff …), jedes Gerät, wird gespeichert |

| Taste | Funktion |
|---|---|
| Space | Play / Stop |
| R | Loop würfeln |
| G | Grab |
| 1–4 (halten) | Stutter 1/4 · 1/8 · 1/16 · 1/32 |
| ← → | Loop um einen Takt verschieben |
| ⌘S | In die Bibliothek merken |
| ⌘Z | Clear rückgängig |

## Technik

| Teil | Umsetzung |
|---|---|
| Capture | ScreenCaptureKit, Audio pro App, 48 kHz Stereo Float (macOS 14+) |
| Retro-Buffer | Ringpuffer, 5 min, thread-sicher |
| Analyse (`Sources/TLCore`, C99) | Spektraler Fluss → Autokorrelation mit Tempo-Prior → Feinsuche ±4 % mit Phasenraster → Oktav-Korrektur über das Bassband → Downbeat aus Bass/Harmoniewechsel gegen Backbeat → Feinjustage auf Sample-Ebene; Tonart per Chroma (Spektralspitzen) + Krumhansl-Profile |
| Loop-Schnitt | Länge samplegenau aus BPM, Start auf Nulldurchgang (±1,5 ms), 6 ms Naht-Überblendung mit dem Material hinter dem Loopende |
| Engine (`tl_engine.c`, C99) | Transport → Stutter → Slicer → Loop + Sampler-Stimmen → 6 Effekte; keine Allokation im Audio-Thread; Offline-Render mit einem Vorlauf, damit Delay-/Reverb-Fahnen nahtlos loopen; 73× Echtzeit mit allen Effekten |
| Wiedergabe | AVAudioSourceNode → AVAudioUnitTimePitch (Warp/Key-Lock), Loop-Tausch an der Loopgrenze, Link-Sync im Audio-Thread |
| Stems / MIDI (`tl_extra.c`) | STFT-HPSS mit Median-Filtern, Wiener-Masken, Mitte/Seite für Vocals; SMF-Writer (Format 0, 96 PPQ) |
| KI-Stems (`Sources/DemucsC`) | demucs.cpp (MIT) + Eigen 3.4 (MPL2, ein kleiner Patch für clang), 48 → 44,1 → 48 kHz mit AVAudioConverter (höchste Qualität); Gewichte werden in der CI aus den offiziellen Meta-Gewichten erzeugt (`.github/workflows/model.yml`) |
| Link (`Sources/LinkC`) | Ableton Link 4.1.1 + Asio (unverändert eingebunden), schmale C-Schnittstelle `tl_link.h` |
| Export | WAV 24 bit, 48 kHz |

Tests (laufen bei jedem Build): Analyse – 10 synthetische Tracks (75–174 BPM, Dur/Moll, versetzter Start) + 10 harte Fälle
(ohne Bass, Rauschen): Tempo 20/20, Tonart 20/20, Downbeat-Fehler ≤ 1,1 ms, Loop-Naht exakt.
Engine – Slicer bitgenau/klickfrei (40 Zufallsmuster), Stutter periodisch und nach dem Loslassen taktgenau, Filter −40 dB, Delay samplegenau, Stabilität bei maximaler Rückkopplung, Sampler-Timing inkl. Swing.
Extras – gültige MIDI-Dateien, Stems light summieren exakt zum Original und treffen die richtigen Quellen.
KI-Stems (Mac-CI mit echtem Modell) – Drums 99 %, Bass 100 %, Other 99 % im richtigen Stem, Summe der Stems −33 dB vom Mix.

## Download & Installieren

### Fertige App – direkter Download

**[L00PTH13F-App.zip](https://github.com/B3L3KTRON/L00PTH13F/releases/latest/download/L00PTH13F-App.zip)** (immer der neueste Build von `main`, auch ohne GitHub-Login)

### Fertige App (CI)

Jeder Push auf `main` baut auf GitHub Actions (macOS 15, Intel-Runner) ein **Universal Binary**
(läuft nativ auf Apple Silicon), testet den DSP-Kern und legt **`L00PTH13F-App.zip`** als Download an
den Lauf: *Actions → macOS Build → neuester Lauf → Artifacts*.

Nach dem Entpacken einmal im Terminal: `xattr -dr com.apple.quarantine L00PTH13F.app`
(die App ist nur ad-hoc signiert), dann nach *Programme* ziehen.

### Ein-Klick: Mac-Builder

Repo klonen (oder per GitHub Desktop) und im Finder **`Build L00P TH13F.command`** doppelklicken.
Der Builder prüft die Command Line Tools (bietet sie bei Bedarf an), holt den neuesten Stand, testet
den DSP-Kern, baut die App, installiert sie nach `~/Applications` und startet sie. Braucht **keine
Xcode-App**. Option im Terminal: `--clean`.

### Manuell

```bash
./scripts/build_app.sh          # testet den C-Kern, baut build/L00PTH13F.app
open build/L00PTH13F.app
```

**Erster Start:** macOS fragt nach „Bildschirm- & Systemaudioaufnahme“ → erlauben, App neu starten
(Knopf NEU STARTEN im gelben Hinweis).

**Fragt immer wieder nach der Erlaubnis?** macOS bindet die Erlaubnis an die Signatur. Die ZIP aus der CI
ist nur ad-hoc signiert – nach jedem Update ist sie für macOS eine „neue“ App. Dann:

1. L00P//TH13F beenden, in *Systemeinstellungen › Datenschutz & Sicherheit › Bildschirmaufnahme* alle
   L00PTH13F-Einträge mit „−“ entfernen
2. Terminal: `tccutil reset ScreenCapture com.b3l3ktron.l00pth13f`
3. Nur **eine** Kopie behalten (in *Programme*), starten, erlauben, NEU STARTEN

Dauerhaft lösen: mit dem Ein-Klick-Builder bauen – er legt einmalig das Zertifikat „L00PTH13F Local
Signing“ im Schlüsselbund an und signiert damit; die Erlaubnis bleibt dann über Updates erhalten.

**Kein Ton aus einer App?** Manche Apps spielen über Hilfsprozesse ab. Dann die Quelle
„Alle Apps (Systemaudio)“ wählen.

## Roadmap

- KI-Stems: Metal/GPU-Beschleunigung, 6-Spur-Modell (Gitarre, Klavier)
- Link: Start/Stop-Sync, Ausgabelatenz ausgleichen
- Sampler: Pattern-Längen ≠ 1 Takt, mehrere Patterns
- Presets für Slicer/FX/Sampler

## Lizenz-Hinweis

Enthält **Ableton Link** (GPLv2 oder später), **demucs.cpp** (MIT), **Eigen** (MPL2); das Demucs-Modell stammt von Meta (MIT). Schriften: **JetBrains Mono** und **Chakra Petch** (beide SIL OFL 1.1, Lizenztexte in `Resources/Fonts`). Für eine kommerzielle, nicht-GPL-Veröffentlichung ist eine Lizenz von Ableton nötig (link-devs@ableton.com).

Beim Veröffentlichen von Samples aus fremden Aufnahmen gelten die üblichen Rechte – die App nimmt nur
auf, was ohnehin auf dem Mac abgespielt wird, und lädt nichts herunter.
