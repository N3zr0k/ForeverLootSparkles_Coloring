# Bugfixes

Details zu behobenen Fehlern. `CHANGELOG.md` nennt nur eine Zeile pro Änderung.

## 2.4.1

### Funkeln nach Kampf oder Ladebildschirm manchmal aus
- **Datei:** `ForeverLootSparkles_Coloring/Sparkles.lua`
- **Ursache:** Die Interaktionstaste (`SoftTargetInteract`) und die Objekt-Symbole (`SoftTargetIconGameObject`) wurden seit 2.3.9 nur in der ersten Minute nach dem Login nachgeprüft. Setzte danach etwas anderes (Kontoeinstellungen vom Server nach einem Ladebildschirm, die Wiederherstellung von Forever Loot Sparkles, ein anderes Addon) einen der Werte auf 0, blieb er aus.
- **Folge:** Ohne diese Werte bekommt das Interaktionsziel keine Namensplakette, an der das Funkeln hängt. Erst Aus- und Einschalten in den Optionen half.
- **Fix:** Geprüft wird jetzt zusätzlich nach jedem Kampf und nach jedem Ladebildschirm (sofort und 3 Sekunden später), weiterhin nicht während einer Pause, im Kampf oder bei offenem NPC-Fenster. Schaltet der Spieler einen der Werte selbst in den Spieloptionen aus (erkannt über `CVAR_UPDATE` bei offenem Optionsfenster, eigene Pausen zählen nicht), bleibt er für die Sitzung aus, bis eine Funkel-Option wieder eingeschaltet wird. Das gilt jetzt auch in der ersten Minute nach dem Login. `/flscolor target` zeigt diesen Zustand an.
- **Status:** gegen eine Mock-API getestet, im Spiel ungetestet.

## 2.3.9

### Funkeln nach dem ersten Login manchmal aus
- **Datei:** `ForeverLootSparkles_Coloring/Sparkles.lua`
- **Ursache:** Beim Start setzte das Addon die Interaktionstaste (`SoftTargetInteract`) und die Objekt-Symbole (`SoftTargetIconGameObject`) nur beim allerersten Mal oder beim Einschalten einer Option zwingend an. Stand einer der Werte beim Login auf 0 (eine Pause von „Sicheres Selbstzaubern“, die das Spiel gespeichert hat, oder Kontoeinstellungen, die der Server nach dem Login nachlädt), blieb er aus. Zusätzlich merkte sich `SetGate` nur intern, ob `SoftTargetNameplateInteract` an ist, und schrieb den Wert nicht neu, wenn ihn danach jemand anderes zurückgesetzt hat.
- **Folge:** Ohne diese Werte bekommt das Interaktionsziel keine Namensplakette, an der das Funkeln hängt. Erst Aus- und Einschalten in den Optionen setzte alles wieder (`ApplyCVars(true)`).
- **Fix:** Beim Start werden die Werte zwingend gesetzt und 5, 15, 30 und 60 Sekunden danach noch einmal geprüft (nicht während einer Pause, im Kampf oder bei offenem NPC-Fenster; im Kampf ausgelassene Prüfungen folgen nach dem Kampf). `SetGate` vergleicht mit dem echten CVar-Wert statt mit dem gemerkten. Wer die Interaktionstaste später in derselben Sitzung ausschaltet, behält sie aus.
- **Status:** Lua-Syntax geprüft, im Spiel ungetestet.

## 2.2.5

### Interaktionstaste am Auktionshaus aus, Interaktionssymbol flackert, Auctionator-Fehler
- **Dateien:** `ForeverLootSparkles_Coloring/Sparkles.lua`, `ForeverLootSparkles_Coloring/IconHider.lua`
- **Ursache:** „Sicheres Selbstzaubern“ schaltete `SoftTargetInteract` auf 0, sobald das Soft-Ziel eine lebende Einheit war, also auch beim Auktionator oder bei Spielern im AH. Ohne Spielerposition wurde nach 3 Sekunden fortgesetzt und sofort wieder pausiert. Jeder dieser CVar-Schreibvorgänge löst `CVAR_UPDATE` mit dem Taint des Addons aus, auch während das AH offen ist.
- **Folge:** Die Interaktionstaste ging am Auktionator nicht oder nur zeitweise, das Interaktionssymbol flackerte, und Addons im AH-Fenster (Auctionator) liefen in Fehler.
- **Fix:** Drei Modi (Aus / Nur im Kampf / Im Kampf und bei Einheiten). Hatte der Spieler die Interaktionstaste selbst an, gilt automatisch „Nur im Kampf“, bis er einen Modus wählt. NPCs mit Dienst-Cursor werden nicht mehr pausiert. Keine CVar-Schreibvorgänge, solange ein NPC-, AH- oder Postfenster offen ist. Wird dieselbe Einheit direkt nach dem Fortsetzen erneut gewählt, verdoppelt sich die Wartezeit (bis 16-fach). IconHider: nur noch die Icon-Textur wird ausgeblendet, der von Blizzard zuletzt gesetzte Alpha-Wert wird wiederhergestellt, die Prüfung läuft ereignisgesteuert (Poller nur noch 1 s), und die NPC-Icon-CVar wird nicht gesetzt, wenn sie nicht lesbar ist.
- **Status:** gegen eine Mock-API getestet, im Spiel ungetestet.

## 2.2.2

### Pausenstatus der Soft-Zielerfassung wurde nicht zurückgesetzt
- **Datei:** `ForeverLootSparkles_Coloring/Sparkles.lua`
- **Ursache:** `local paused` war erst nach `ApplyCVars` und `RestoreCVars` deklariert. Beide Funktionen schrieben deshalb eine globale Variable `paused` statt der lokalen; der lokale Pausenstatus blieb nach dem Zurücksetzen erhalten.
- **Folge:** Nach dem Aus-/Einschalten des Funkelns oder „Sicheres Selbstzaubern“ konnte eine alte Pause (z. B. „unit“) hängen bleiben, sodass `Pause()` früh zurückkehrte. Zusätzlich landete `paused` im globalen Namensraum.
- **Fix:** Deklaration vor `ApplyCVars` verschoben. Gefunden durch luacheck.
- **Status:** nur per luacheck geprüft, im Spiel ungetestet.
