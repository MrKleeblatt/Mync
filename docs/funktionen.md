# Funktionsstand des Players

Abgleich mit dem Plan in [player-plan.md](player-plan.md).
✅ = umgesetzt und getestet · ◐ = teilweise · ⏳ = offen

## Bibliothek & Navigation
| Funktion | Stand | Anmerkung |
|---|---|---|
| Ansicht „Ordner“ mit Brotkrumen | ✅ | einzige Ansicht der Musik; Zurücktaste geht einen Ordner nach oben bis zum Musikordner; am Handy wischt man zwischen Ordner, Warteschlangen, Statistik, Sync und Einstellungen; Antippen eines Titels öffnet das Kontextmenü (Abspielen, Als Nächstes …); Kontextmenü auch für ganze Ordner |
| Schnelles Einlesen | ✅ | liest nur Dateiköpfe (Tags, Dauer); die Prüfsummen für den Sync (ganze Datei) entstehen danach im Hintergrund, der Sync wartet auf sie |
| Liste „Alle Titel“ | – | entfernt; Suche und Ordner genügen |
| Ordner sortieren | ✅ | Dateiname A–Z / Z–A, neueste / älteste zuerst (Zeitpunkt, zu dem die Datei in die Bibliothek kam; Ordner nach ihrem neuesten Titel); gilt auch fürs Abspielen eines Ordners |
| Suche über Titel, Künstler, Album, Pfad – findet auch Ordner | ✅ | Strg+F |
| Kurze Titel ausblenden | ✅ | Einstellungen |
| Mehrere Musikordner | ✅ | weitere Ordner erscheinen als eigene Ordner in der Bibliothek; der Hauptordner wird mit dem Handy abgeglichen |
| Ausschlüsse | ✅ | Muster wie `*.wav`, `Hörproben`, `Podcasts/**/*.mp3` |
| Ansichten nach Album, Künstler, Genre, Komponist | – | bewusst entfernt (nicht benötigt) |
| Playlists, Favoriten | – | bewusst entfernt; dafür Statistik-Listen |

## Statistik & Vorschläge
| Funktion | Stand | Anmerkung |
|---|---|---|
| Hörprotokoll | ✅ | `history.jsonl`: was, wann, wie lange (Spulen zählt nicht), übersprungen |
| „Am meisten gehört“ – dieser/letzter Monat, Jahr, gesamt | ✅ | abspielen, mischen, als neue Warteschlange |
| Hörzeit nach Tageszeit und Wochentag | ✅ | Diagramme mit Tooltip, auch als Tabelle |
| Meistgehörte Ordner | ✅ | |
| Vorschläge | ✅ | lange nicht gehört, Unbekanntes aus Lieblingsordnern, mehr vom Künstler, passend zur Tageszeit, neu hinzugefügt; oft Übersprungenes bleibt außen vor |

## Kapitel
| Funktion | Stand | Anmerkung |
|---|---|---|
| Kapitel aus Tags | ✅ | MP3 (ID3 CHAP), FLAC/Ogg/Opus (CHAPTERxxx), M4A/M4B (chpl) |
| Kapitel aus Text wie bei YouTube | ✅ | aus Beschreibung/Kommentar oder `<name>.description` (yt-dlp), `<name>.chapters.txt` |
| Springen | ✅ | Kapitelliste, vor/zurück, Bild ↑/↓, Marken auf dem Fortschrittsbalken |
| Kapitel-Menü | ✅ | eigene Zeitleiste zum Spulen im Kapitel, vor/zurück, Liste aller Kapitel; Zurück schließt es |

## Hörbücher
| Funktion | Stand | Anmerkung |
|---|---|---|
| Erkennung | ✅ | Endung `.m4b`, Genre „Hörbuch“, „Hörspiel“, „Audiobook“ oder „Spoken Word“, oder Ordner von Hand markiert (Ordner-Menü „Als Hörbuch behandeln“) |
| Mehrere Dateien = ein Hörbuch | ✅ | gleicher Ordner und gleiches Album; Reihenfolge nach Disc, Tracknummer, Dateiname (unabhängig von der Ordner-Sortierung); im Ordner Buch-Symbol mit Kapitelzahl und Dauer |
| Player | ✅ | Buchtitel und Autor; die Dateien sind die Kapitel; Zeitleiste, Spulen und Kapitel-Menü über das ganze Buch (auch über Dateigrenzen) |
| Fortsetzen | ✅ | „Abspielen“ des Buchs setzt an der zuletzt gehörten Stelle fort; nach dem Ende wieder von vorn. Einzeldatei (`.m4b`) wie andere lange Dateien |
| Statistik | ✅ | ein Eintrag je Buch; eine Hörsitzung (Pausen unter 30 min) zählt als eine Wiedergabe; Weiterschalten zählt nicht als übersprungen; nicht in Vorschlägen und nicht in „Top abspielen“ |

## Audio-CD (Linux)
| Funktion | Stand | Anmerkung |
|---|---|---|
| Erkennen | ✅ | Laufwerke (`/dev/sr*`) werden alle 2 s abgefragt (ioctl, weckt das Laufwerk nicht); mit eingelegter Audio-CD erscheint der Reiter „Audio-CD“ (nur PC, nicht Android), beim Auswerfen verschwindet er |
| Reiter „Audio-CD“ | ✅ | Tracks wie ein Album: Abspielen, Zufällig, Als Nächstes/Anhängen, Auswerfen; bei mehreren Laufwerken Auswahl oben |
| Abspielen | ✅ | direkt von der CD, ohne Kopieren (libmpv mit `cdda`): jeder Track ist ein eigener Eintrag der Warteschlange „Audio-CD“ (mpv spielt ihn als Ausschnitt des CD-Datenstroms), Wiedergabebildschirm, Medientasten, MPRIS wie bei Dateien; CD-Extra/Mixed Mode: nur die Audio-Tracks |
| Kommandozeile | ✅ | `mync --cd [GERÄT] [--track N]` oder `mync cdda:///dev/sr0#3`; läuft mync schon, übernimmt es den Befehl (Fenster bleibt, wo es ist); `mync --help` |
| Starten von außen | ✅ | MPRIS `OpenUri` mit `cdda://<Gerät>[#<Track>]`, z. B. `playerctl open 'cdda:///dev/sr0#3'`; holt das Fenster nach vorn |
| Auswerfen | ✅ | Tracks der CD verschwinden aus allen Warteschlangen (leere Warteschlangen fallen weg); nach einem Neustart sind sie ebenfalls weg |
| Namen von MusicBrainz | ✅ | Titel, Interpret, Album, Jahr und Cover über die Disc-ID (unbekannt: ähnliches Inhaltsverzeichnis, dann Hinweis „Namen prüfen“); gesendet wird nur das Inhaltsverzeichnis; Antworten und Cover im Cache. Abschaltbar in den Einstellungen („Audio-CD“) und im Reiter für jede CD einzeln, wenn die Namen nicht passen; bei mehreren Ausgaben Auswahl im Reiter (wird je CD gemerkt) |
| Grenzen | – | ohne MusicBrainz nur „Track 1“ … (CD-Text wird nicht gelesen); kein Hörprotokoll, keine Lyrics/Tags/Analyse; keine Überblendung zwischen CD-Tracks |

## Wiedergabe & Warteschlangen
| Funktion | Stand | Anmerkung |
|---|---|---|
| **Mehrere Warteschlangen**, jede mit eigener Position | ✅ | Wechsel setzt exakt dort fort, wo die Warteschlange stand; lief gerade Musik, wird pausiert (weiter mit Play) |
| Als Nächstes / ans Ende / in neue Warteschlange | ✅ | ohne Unterbrechung des laufenden Titels |
| Umsortieren, Entfernen, Mischen, Leeren, Umbenennen | ✅ | wie Musicolet: lange auf einen Titel drücken → auswählen, mit Griff ≡ verschieben, „Entfernen“ (rückgängig machbar) / „Als Nächstes“; „⋯“ je Titel; Suche in der Warteschlange; Wechsel über „N. Name ⌄“ |
| Warteschlange sortieren | ✅ | wie Ordner (Knopf neben „Mischen“); der laufende Titel spielt weiter |
| Große Ordner abspielen (Android) | ✅ | Dateifreigaben werden parallel im Hintergrund geholt und für alle Warteschlangen behalten – die Oberfläche bleibt bedienbar, Wechsel ohne Warten |
| Fortsetzen nach Neustart | ✅ | Zustand in `state.json` (atomar gespeichert) |
| Wiederholen aus / Warteschlange / Titel | ✅ | je Warteschlange |
| Lückenlose Wiedergabe | ✅ | mpv `gapless-audio` |
| Lautstärke 0 pausiert | ✅ | beim Aufdrehen geht es weiter (nur wenn die Pause von der Lautstärke kam); gilt auch für die Systemlautstärke: Android über die Medienlautstärke, Linux über das Standard-Ausgabegerät (stumm zählt als 0) – per `pactl subscribe` (PulseAudio/pipewire-pulse), sonst `wpctl` bzw. `amixer` im Sekundentakt |
| Spulen | ✅ | Knöpfe und ←/→, Schrittweite 5–60 s einstellbar, Umschalt+←/→ = 1 min |
| Geschwindigkeit | ✅ | 0,5–2× |
| ReplayGain (Titel/Album) | ✅ | |
| Überblenden (Crossfade) | ✅ | 2–12 s, gleiche Leistung; nicht bei Hörbüchern, wahlweise nicht innerhalb eines Albums |
| Position je Datei (Hörbücher) | ✅ | ab einstellbarer Länge (Standard 20 min), auch über Warteschlangen hinweg; Anzeige „gemerkt / Länge“ |
| Tonhöhe, Balance | ✅ | ±6 Halbtöne (rubberband), Balance links/rechts |
| **Applaus überspringen** | ✅ | erkennt Applaus am Anfang und Ende (Live-Aufnahmen), Knopf „Applaus überspringen“ oder automatisch (Einstellungen) |
| Visualisierung | ✅ | Wellenform des Titels hinter der Zeitleiste, bewegt sich mit dem Pegel; Applaus hinterlegt; abschaltbar |
| Linux-Optik | ✅ | Seitenleiste statt Navigationsleiste, Menüs als Kontextmenü aus Milchglas an der Maus bzw. am Knopf (Tastatur: Pfeile, Enter, Esc), ruhiger Nebel im Hintergrund (Shader, wabernd/still/aus) hinter leicht durchscheinenden Flächen, einheitliche Schriftgrößen (eine Grundgröße, eine kleine; Hervorhebung fett), neutrale Grautöne, Schrift und Akzentfarbe vom Desktop (KDE `kdeglobals`, GNOME, GTK-Einstellungen, fontconfig), Festbreitenschrift für Zeiten, kleiner und eckiger als auf Android, weiche Seitenwechsel |

## Tags, Lyrics, Cover
| Funktion | Stand | Anmerkung |
|---|---|---|
| **Tag-Editor** einzeln und für mehrere Dateien | ✅ | MP3, FLAC, Ogg Vorbis, Opus, M4A/M4B, WAV; Audiodaten werden per Hash geprüft |
| Cover anzeigen (eingebettet oder `cover.jpg`/`folder.jpg` …) | ✅ | im Wiedergabebildschirm füllend oder ganz (Einstellung „Bild“) |
| Cover ändern/entfernen | ✅ | JPEG/PNG, alle Formate |
| Eingebettete Lyrics anzeigen und bearbeiten | ✅ | Bild antippen zeigt sie, Zurück wieder das Bild |
| Synchronisierte Lyrics (`.lrc` daneben oder eingebettet) | ✅ | mitlaufend, Zeile antippen springt dorthin |
| LRC-Editor | ✅ | beim Hören je Zeile Eingabetaste drücken; „Pause“ (P) setzt Platzhalter fürs Vorspiel und Zwischenspiele; gespeichert wird immer in den Tags (`.lrc` nur bei Formaten ohne Tags) |
| Liedtext aus dem Internet | ✅ | LRCLIB (lrclib.net), ohne Anmeldung; Editor sucht von selbst, wenn noch kein Text da ist; synchron übernehmen oder nur den Text; gesendet werden nur Titel, Interpret, Album und Länge |
| Umbenennen nach Tag-Muster | ✅ | z. B. `/{albumartist}/{album}/{track} {title}`, mit Vorschau; Lyrics/Kapiteldateien wandern mit |

## Klang, Steuerung, System
| Funktion | Stand | Anmerkung |
|---|---|---|
| Equalizer | – | entfernt (nicht benötigt); Balance und ReplayGain unter „Klang“ |
| Sleeptimer (nach Zeit mit Ausblenden, nach Titelende) | ✅ | |
| MPRIS (Medientasten, GNOME/KDE-Mediensteuerung, `playerctl`) | ✅ | „Raise“ holt das Fenster nach vorn; „OpenUri“ spielt Audio-CDs (`cdda://`) |
| Android-Mediensitzung | ✅ | Benachrichtigung, Sperrbildschirm, Medienausgabe (auch „Wiedergabe fortsetzen“ nach Neustart), Kopfhörer-/Bluetooth-Tasten, Spulen; Wiedergabe im Hintergrund; Benachrichtigungstöne anderer Apps machen nur kurz leiser statt zu unterbrechen, bei Anrufen Pause und danach weiter |
| Android: nur freigegebene Ordner | ✅ | Musikordner über die Ordnerauswahl des Systems; keine Speicherberechtigung, kein „Zugriff auf alle Dateien“ |
| Tastenkürzel | ✅ | nur am PC; greifen nicht beim Tippen in Textfeldern |
| Logbuch | ✅ | Einstellungen → Info und Updates: Meldungen, Netzverkehr und Fehler seit dem Start, filtern, kopieren; Widgets zeigen nur kurz „lädt / erfolgreich / fehlgeschlagen“ |
| Design **Graphit** | ✅ | eigenes dunkles Design (warme Grautöne, Kupfer, flache Formen); das einzige Design |

| Sicherung & Wiederherstellen | ✅ | eine `.mync-backup`-Datei: Einstellungen, Warteschlangen, Statistik, Positionen, wahlweise Kopplungen |
| Mini-Player-Fenster | ✅ | Strg+M, klein und immer im Vordergrund (Linux; unter Wayland je nach Compositor) |
| Trayicon (PC) | ✅ | Esc ganz oben versteckt das Fenster in den Tray statt mync zu beenden; Linksklick zeigt/versteckt, Menü: Abspielen/Pause, Nächster Titel, Stopp, mync anzeigen, Beenden; StatusNotifierItem (KDE, GNOME mit AppIndicator, waybar), sonst klassisches Trayicon (i3bar, polybar, XFCE) |
| Nur eine Instanz (PC) | ✅ | ein weiterer Start holt das laufende mync nach vorn (auch aus dem Tray) |
| Teil-Updates über GitHub-Releases | ✅ | Linux: nur geänderte Dateien, auf Wunsch automatisch; Android: nur geänderte Teile der APK (wie Kassenbon), Installieren bestätigt man in Android; siehe [updates.md](updates.md) |
| Sync mit dem Handy | ✅ | siehe unten und [sync-konzept.md](sync-konzept.md) |

## Sync mit dem Handy
mync läuft auf PC und Handy; abgeglichen wird der Hauptmusikordner.

1. **Koppeln (einmalig):** Auf einem Gerät unter *Sync* „Kopplung erlauben“,
   auf dem anderen „Gerät suchen“ (oder Adresse eingeben). Beide zeigen einen
   6-stelligen Code – stimmt er überein, auf beiden bestätigen.
2. **Abgleichen:** „Jetzt abgleichen“. Beide Geräte lesen ein und zeigen ihre
   **Inbox**: neue Dateien, Umbenennungen/Verschiebungen, geänderte Tags,
   ersetzte Aufnahmen, Löschungen und Konflikte – jeweils mit *Annehmen*,
   *Nicht jetzt* oder *Immer ignorieren*. Löschungen werden nur einzeln oder
   ausdrücklich mit angenommen.
3. **Anwenden:** Umbenennungen ohne Übertragung, Tags nach Möglichkeit direkt
   geschrieben, sonst die Datei übertragen (SHA-256-geprüft). Gelöschtes
   landet 30 Tage in `.mync-trash/`. Auf Android sieht die Mediendatenbank
   (und damit Musicolet) die Änderungen von selbst.
4. **Fertig:** Der gemeinsame Stand wird gespeichert – nicht Angenommenes
   erscheint beim nächsten Mal wieder.

Der Abgleich läuft **im Hintergrund** weiter: auf Android bei gesperrtem
Bildschirm über einen Vordergrunddienst mit Benachrichtigung („Abgleich mit
…“; erlaubt Android ihn nicht, bleibt stattdessen der Bildschirm an), unter
Linux verhindert `systemd-inhibit` Ruhezustand und Leerlauf-Sperre. Ist ein
Gerät fertig, darf man dort schließen – es bleibt unsichtbar verbunden, bis
das andere ebenfalls fertig ist. Schließen mitten im Abgleich fragt nach, weil
es ihn auf beiden Geräten beendet.

Verbindung: TCP im Heimnetz (Port 47788; Suche per mDNS `_mync._tcp` und
UDP 47789 – in der Firewall des Rechners freigeben; unter NixOS macht das
`programs.mync.enable` aus dem Modul der Flake),
Ende-zu-Ende verschlüsselt (X25519 + ChaCha20-Poly1305); fremde Geräte ohne
Kopplung werden abgelehnt.

## Wie die Analyse funktioniert
![Wellenform mit erkanntem Applaus](screenshots/visualisierung.png)

Für jeden laufenden und den nächsten Titel dekodiert eine eigene, stumme
mpv-Instanz im Hintergrund (`ao=pcm`, so schnell wie möglich):

- **Wellenform:** Betrag des Signals auf 200 Hz geglättet (Hüllkurve) →
  480 Balken und ein Pegelverlauf mit 20 Werten/s. Eine 25-min-Datei
  braucht etwa 3 s.
- **Applaus:** die ersten und letzten 60 s mit 16 kHz. Je Block von 64 ms
  wird verglichen, ob die Feinstruktur des Spektrums zum vorigen Block
  passt: Bei Musik bleiben Töne und Obertöne an ihrer Stelle (auch bei
  verzerrten Gitarren), bei Applaus ist sie jedes Mal zufällig. Überwiegt
  das in jeder Sekunde, ist es Applaus (mindestens 2 s, Stille davor/danach
  wird übersprungen; reines Rauschen ohne Übergang zu Musik zählt nicht).

Ergebnisse liegen im Cache (`…/analysis/`) und bleiben beim Umbenennen und
Taggen gültig.

## Tastenkürzel
Die Belegung steht in einer **TOML-Datei**, aufgebaut wie die `config.toml`
von [Helix](https://helix-editor.com): unter Linux
`~/.config/mync/keys.toml` (bzw. `$XDG_CONFIG_HOME/mync/`), auf Android im
Datenordner. Bearbeiten unter *Einstellungen → Tastenkürzel* (in der App
oder „Im Editor öffnen“); Änderungen an der Datei gelten sofort, Fehler
werden mit Zeilennummer angezeigt.

```toml
preset = "helix"          # Vorlage: "standard" (klassisch) oder "helix"

[keys.normal]
"C-q" = "quit"            # Strg+Q
p = "no_op"               # Belegung der Vorlage entfernen
[keys.normal.g]           # Tastenfolge: g, dann …
x = "goto_sync"

[keys.menu]               # gilt, solange ein Menü/Dialog/Popover offen ist
x = "close"
```

Tasten: `C-` Strg, `A-` Alt, `S-` Umschalt; `space`, `ret`, `esc`, `tab`,
`backspace`, `del`, Pfeile `up`/`down`/`left`/`right`, `home`, `end`,
`pageup`, `pagedown`, `F1`…`F12`, `minus`, `menu` (Menütaste), Medientasten
`media_play_pause`/`media_next`/`media_prev`, sonst das Zeichen selbst
(`"/"`, `"?"`, `"G"`). Alle Befehle stehen kommentiert in der angelegten
Datei und in der Befehlspalette.

**Vorlage „standard“**

| Taste | Aktion |
|---|---|
| Leertaste | Abspielen / Pause |
| Strg + → / ← | Nächster / vorheriger Titel |
| → / ← | Spulen (Schrittweite einstellbar) |
| Umschalt + → / ← | 1 min vor / zurück |
| Bild ↑ / Bild ↓ | Vorheriges / nächstes Kapitel |
| Strg + ↑ / ↓ | Lauter / leiser |
| Strg + R | Wiederholen umschalten |
| Strg + S | Warteschlange mischen |
| Strg + F | Suche im offenen Ordner |
| F5 | Bibliothek neu einlesen |
| Strg + P | Befehlspalette |
| F1 | Tastenbelegung anzeigen |
| Esc | Eingabefeld verlassen / Wiedergabebildschirm schließen / zurück; ganz oben: in den Tray |
| Strg + M | Mini-Player ein/aus |
| ↑ / ↓, Pos1 / Ende, Eingabe | Zeile wählen, Anfang / Ende, öffnen bzw. abspielen |
| Umschalt + F10, Menütaste | Kontextmenü der Zeile |
| F6 | Bereich wechseln (Ordner ↔ Warteschlange) |
| *in Menüs:* ↑ / ↓, Eingabe, Esc | wählen, ausführen, schließen |

**Vorlage „helix“** – modal wie Helix: Im Normalmodus (NOR) sind Tasten
Befehle, in einem Eingabefeld (INS) wird getippt, Esc führt zurück. Nach
einer Präfix-Taste zeigt ein Fenster, wie es weitergeht.

| Taste | Aktion |
|---|---|
| j / k | Auswahl nach unten / oben |
| l, o, Eingabe / h | Öffnen bzw. abspielen / Ordner nach oben |
| O | Kontextmenü der Zeile |
| g g / G (auch g e) | Zum Anfang / zum Ende |
| Strg + D / Strg + U | Halbe Seite nach unten / oben |
| g h | Zum Musikordner |
| tab, Strg+W w · Strg+W h / l | Bereich wechseln · zum Ordner / zur Warteschlange (dort führt auch h zurück zum Ordner) |
| g l, g q, g s, g y, g o | Ordner, Warteschlangen, Statistik, Sync, Einstellungen |
| g p | Wiedergabebildschirm |
| / | Suche im offenen Ordner (auch Strg + F) |
| : | Befehlspalette |
| ? | Tastenbelegung anzeigen |
| p | Abspielen / Pause |
| w / b | Nächster / vorheriger Titel |
| ] t, [ t · ] c, [ c · ] q, [ q | Titel · Kapitel · Warteschlange vor / zurück |
| . / , | Spulen (Schrittweite) |
| > / < | 1 min vor / zurück |
| + / - | Lauter / leiser |
| Leertaste … | Menü: Leertaste Play/Pause, f Suche, b Warteschlange wählen, r Wiederholen, s Mischen, m Mini-Player, t Sleeptimer, v Klang, x Tempo, ? Befehle, k Belegung |
| *in Menüs:* j / k, l / Eingabe, h / q / Esc, g / G | wählen, ausführen, schließen, Anfang / Ende |

In der Ordneransicht bewegt man sich **wie in Yazi**: Mit der Tastatur ist
immer eine Zeile gewählt. `l` betritt einen Ordner (gewählt ist dort der
erste Eintrag bzw. der, auf dem man zuletzt stand) oder spielt einen Titel
sofort ab; `h` geht nach oben und wählt den Ordner, aus dem man kam. Ordner-
und Warteschlangen-Bereich merken sich ihre Zeile, der aktive Bereich hat
einen Rahmen in Akzentfarbe. Öffnet sich per Tastatur ein Menü, ist der
erste Eintrag schon gewählt; Wiedergabetasten wirken dort nicht.

Im LRC-Editor gelten eigene Tasten: Eingabe / P / Rücktaste / ↑↓ / −+ – Zeit
setzen / Pause einfügen / zurück / Zeile wählen / 0,1 s verschieben.

## Wie getestet
- Zig-Kern: `zig build test` (Hashes, Tag-Lesen/-Schreiben für alle Testdateien,
  Gegenprobe mit mutagen und ffmpeg, Dauer gegen ffprobe).
- App: `flutter test` (Warteschlangen-Logik, LRC-Parser und -Format, Umbenennungsmuster,
  Statistik, Sync-Kanal und kompletter Sync zweier Geräte, mehrere Musikordner,
  Sicherung, FFI gegen den echten Kern).
- Tag-Schreiben: für jede Testdatei bitgleiche PCM-Dekodierung (ffmpeg) vor und
  nach dem Schreiben, Ergebnis mit mutagen gelesen; faststart-M4A und lange
  Opus/Vorbis-Dateien mehrfach umgetaggt.
- Oberfläche: unter Xvfb mit xdotool bedient (Abspielen, Warteschlangen wechseln,
  Als Nächstes, Tag-Editor mit Cover, Lyrics und LRC-Editor, Umbenennen,
  Klang, Überblenden, Hörbuch-Position, Mini-Player, Sync zwischen zwei
  Fenstern, Neustart mit Fortsetzen) und
  MPRIS mit `playerctl` geprüft. Ohne Soundkarte – die Tonausgabe selbst ist
  noch auf einem echten Rechner zu prüfen.
