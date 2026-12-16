# L00P//TH13F

**Sample anything you hear.** Mac-App nach dem Vorbild von true//loop, aber nicht auf den Browser beschränkt:
L00P//TH13F greift den Ton **jeder App** ab (Chrome, Safari, Spotify, VLC …), hält ständig die letzten
5 Minuten im **Retro-Buffer** und schneidet daraus auf Knopfdruck einen taktgenauen Loop – mit
erkanntem Tempo, Downbeat und Tonart. Raus geht's per Drag & Drop direkt ins DAW.

## Workflow

1. Quelle wählen (oben rechts) → **ACTIVE** einschalten.
2. Irgendwas abspielen (YouTube-Video im Browser, Spotify, …).
3. **GRAB** holt die letzten 15 s / 30 s / 60 s / 2 min – auch nachträglich.
4. Tempo, Raster und Tonart werden erkannt, der Loop sitzt auf der „Eins“.
5. Loop ziehen (Takte, mit ⌥ Schläge), Länge 1–16 Takte, **RANDOMIZE LOOP** würfelt eine neue Stelle.
6. **PLAY** – neue Loops werden exakt an der Loopgrenze getauscht, nichts fällt aus dem Takt.
7. WAV-Knopf ins DAW **ziehen** oder klicken zum Speichern. Dateiname: `L00PTH13F_121bpm_Amin_2bars_Chrome.wav`.

Audiodateien lassen sich auch einfach ins Fenster ziehen.

| Taste | Funktion |
|---|---|
| Space | Play / Stop |
| R | Loop würfeln |
| G | Grab |
| ← → | Loop um einen Takt verschieben |

## Technik

| Teil | Umsetzung |
|---|---|
| Capture | ScreenCaptureKit, Audio pro App, 48 kHz Stereo Float (macOS 14+) |
| Retro-Buffer | Ringpuffer, 5 min, thread-sicher |
| Analyse (`Sources/TLCore`, C99) | Spektraler Fluss → Autokorrelation mit Tempo-Prior → Feinsuche ±4 % mit Phasenraster → Oktav-Korrektur über das Bassband → Downbeat aus Bass/Harmoniewechsel gegen Backbeat → Feinjustage auf Sample-Ebene; Tonart per Chroma (Spektralspitzen) + Krumhansl-Profile |
| Loop-Schnitt | Länge samplegenau aus BPM, Start auf Nulldurchgang (±1,5 ms), 6 ms Naht-Überblendung mit dem Material hinter dem Loopende |
| Wiedergabe | AVAudioSourceNode, echtzeitsicher (keine Allokation im Audio-Thread), Loop-Tausch an der Loopgrenze |
| Export | WAV 24 bit, 48 kHz |

Tests des DSP-Kerns: 10 synthetische Tracks (75–174 BPM, Dur/Moll, versetzter Start) + 10 harte Fälle
(ohne Bass, Rauschen): Tempo 20/20, Tonart 20/20, Downbeat-Fehler ≤ 1,1 ms, Loop-Naht exakt.

## Bauen

Voraussetzung: Xcode 15+ (bzw. Command Line Tools) auf Apple Silicon.

```bash
./scripts/build_app.sh          # testet den C-Kern, baut build/L00PTH13F.app
open build/L00PTH13F.app
```

Oder über GitHub Actions (`.github/workflows/build.yml`, `macos-15`): Das fertige App-Zip liegt als
Artefakt `L00PTH13F-app` am Build.

**Erster Start:** macOS fragt nach „Bildschirm- & Systemaudioaufnahme“ → erlauben, App neu starten.
Die App ist nur ad-hoc signiert. Bei einem Download aus GitHub einmal
`xattr -dr com.apple.quarantine L00PTH13F.app` ausführen. Nach jedem neuen Build fragt macOS die
Erlaubnis erneut ab (die Signatur ändert sich).

**Kein Ton aus einer App?** Manche Apps spielen über Hilfsprozesse ab. Dann die Quelle
„Alle Apps (Systemaudio)“ wählen.

## Roadmap

- **Stems:** Drums / Bass / Vocals / Rest lokal per HTDemucs (CoreML)
- **Sampler-Tab:** Slices auf 16 Pads, Melody / Chords / Rhythm, Swing, Velocity, Würfel mit „mild ↔ wild“
- **FX-Tab:** Filter, Delay, Reverb, Saturation, Chorus, Phaser – einzeln würfelbar
- **Warp & Key-Lock:** Loop auf Projekttempo/-tonart ziehen (Rubber Band – Lizenz beachten: GPL oder kommerziell)
- **Ableton Link**, MIDI-Export, MIDI-Learn
- **Loop-Bibliothek** mit Quelle, BPM, Tonart und Tags

Beim Veröffentlichen von Samples aus fremden Aufnahmen gelten die üblichen Rechte – die App nimmt nur
auf, was ohnehin auf dem Mac abgespielt wird, und lädt nichts herunter.
