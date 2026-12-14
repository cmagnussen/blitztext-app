# Datenschutz

Blitztext hat kein Backend. Es sammelt, sendet oder speichert keine Daten auf Servern von Blitztext oder Blackboat.

Diese Seite beschreibt die Mac-App und weiter unten die [iPhone-App](#iphone-app). English version: [Privacy](privacy.md). Blitztext ist ein Projekt von Blackboat; das [Impressum](https://www.blackboat.com/impressum) nennt das verantwortliche Unternehmen, und die [Datenschutzerklärung von Blackboat](https://www.blackboat.com/datenschutz) erklärt deine Rechte. Fragen: blitztext@blackboat.com.

## Was auf deinem Mac bleibt

- **Audio:** wird auf deinem Mac aufgenommen und mit einem lokalen Modell in Text umgewandelt (Parakeet, Cohere Transcribe oder Whisper; Meetings nutzen immer Parakeet). Temporäre Aufnahmen werden nach jedem Ablauf gelöscht. Ein Diktat, dessen Transkription gescheitert ist, bleibt bis zu 24 Stunden auf deinem Mac, verschlüsselt mit einem Schlüssel aus dem macOS-Schlüsselbund, damit du es im Menü noch einmal transkribieren kannst; danach wird es gelöscht.
- **Schreibmodi mit Apple Intelligence:** laufen auf deinem Mac.
- **Einstellungen, Wörterbuch, Anweisungen:** lokaler Speicher der App.
- **Verlauf (optional):** auf deinem Mac verschlüsselt mit einem Schlüssel aus dem macOS-Schlüsselbund, so lange aufbewahrt, wie du wählst (aus, 24 Stunden, 7 Tage).
- **API-Keys** für einen optionalen Modell-Anbieter: im macOS-Schlüsselbund.
- **Text am Cursor:** Wenn ein Diktat beginnt und wenn es endet, liest Blitztext das Textfeld im Fokus über die Bedienungshilfen, um Leerzeichen und Großschreibung anzupassen. Passwortfelder werden nie gelesen. Der Text bleibt auf deinem Mac, außer du schaltest „KI-Modi sehen den Text am Cursor“ ein (siehe unten).
- **Meetings:** Das Mikrofon und bei Online-Meetings der Ton deines Macs werden auf deinem Mac aufgenommen und transkribiert; auch die Sprechererkennung läuft dort. Das Audio wird nach der Auswertung gelöscht; ein Meeting, das nie ausgewertet wurde, behält sein Audio 30 Tage, dann wird es ebenfalls gelöscht. Die Aufnahmen sind von Time Machine ausgenommen. Transkript, Zusammenfassung und Live-Notizen liegen verschlüsselt auf deinem Mac und bleiben in deinen Backups, damit ein wiederhergestellter Mac seine Meetings behält. „Audiodatei auswerten“ wertet eine Audiodatei, die du auswählst, genauso aus: Die Datei selbst wird nur gelesen, ihre umgewandelte Kopie wird wie eine Aufnahme behandelt (von Time Machine ausgenommen, nach der Auswertung gelöscht, sonst nach 30 Tagen). Der Sichern-Knopf an einem Meeting-Ergebnis schreibt es als Markdown-Datei in einen Ordner, den du auswählst. Diese Datei ist nicht verschlüsselt, Blitztext löscht sie nicht, und sie geht dorthin, wohin dieser Ordner geht (Backups, ein Sync-Dienst); das Sichern-Fenster sagt das. Live-Notizen und Zusammenfassung nutzen nur das lokale Sprachmodell, Apple Intelligence oder einen Modell-Server auf diesem Mac („Eigene Adresse“ auf localhost), nie einen Anbieter im Internet, egal was für die Schreibmodi eingestellt ist. Eine Adresse auf localhost kann auch ein Tunnel zu einem anderen Rechner sein (zum Beispiel eine SSH-Portweiterleitung); dann geht der Text dorthin, wohin du diesen Tunnel eingerichtet hast.
- **Browser-Adresse:** Nur wenn du unter „Modus je App“ eine Website eingetragen hast, liest Blitztext beim Blitztext-Kürzel die Adresse des vordersten Browser-Tabs, um den Modus zu wählen. Sie bleibt auf deinem Mac.

## Wann Daten deinen Mac verlassen

- **Modell-Download:** Wenn du ein Sprachmodell oder das optionale lokale Sprachmodell für Meetings lädst, kommt es von Hugging Face (huggingface.co). Hugging Face sieht die Anfrage, wie bei jedem Download.
- **Optionaler Modell-Anbieter:** Wenn du einen eigenen Anbieter mit API-Key einträgst, geht der *erkannte Text* der Schreibmodi direkt von deinem Mac an diesen Anbieter. Audio nie. Es gelten dein Vertrag und die Datenschutzbedingungen des Anbieters.
- **Text am Cursor für die Schreibmodi (standardmäßig aus):** Ist „KI-Modi sehen den Text am Cursor“ an, geht der Text um deinen Cursor mit an den Schreibmodus. Mit Apple Intelligence bleibt er auf deinem Mac; mit deinem eigenen Modell-Anbieter geht er an diesen Anbieter.
- **Webhook (standardmäßig aus):** Schaltest du ihn unter Einstellungen > Allgemein > Webhook ein, geht der fertige Text der Quellen, die du auswählst (Diktate, Schreibmodi, transkribierte Audiodateien), als JSON an die Adresse, die du festlegst, zum Beispiel einen n8n-Workflow. Audio nie, und Meetings gehen nie an den Webhook. Die Adresse muss HTTPS nutzen (einfaches HTTP nur für localhost). Adresse und Token liegen im Schlüsselbund dieses Macs; das Token geht als Header `X-Blitztext-Token` mit.
- **Update-Prüfung:** Blitztext fragt die GitHub-Releases dieses Repositorys nach einer neuen Version (Sparkle). GitHub sieht die Anfrage, wie bei jedem Download. Abschalten unter Einstellungen > Allgemein > Über Blitztext. Auf Macs, auf denen Blackboats Jamf Blitztext installiert hat, prüft Blitztext nicht; Updates kommen dort über Jamf.

## Zwischenablage

Zum Einfügen legt Blitztext den Text in die Zwischenablage und stellt danach deine vorherige Zwischenablage wieder her. Liest innerhalb von 5 Sekunden keine App den Text (zum Beispiel weil kein Textfeld den Fokus hat), bleibt der Text stattdessen in der Zwischenablage, damit das Diktat nicht verloren geht, und Blitztext sagt dir das. Programme, die die Zwischenablage protokollieren, können den Text sehen, solange er dort liegt.

Die Kopier-Knöpfe an einem Meeting legen den Text als reinen und als formatierten Text in die Zwischenablage; dort stellt Blitztext die vorherige Zwischenablage nicht wieder her.

## Vertrauliche Inhalte

Transkription und die Modi mit Apple Intelligence laufen lokal. Wenn du einen externen Modell-Anbieter einrichtest, prüfe, ob deine Inhalte dorthin gehen dürfen.

## iPhone-App

Die iPhone-App braucht kein Konto und spricht mit keinem Server von Blitztext oder Blackboat. Sie enthält keine Analyse, keine Werbung und kein Tracking.

### Was auf deinem iPhone bleibt

- **Audio:** wird auf deinem iPhone aufgenommen und mit einem lokalen Modell in Text umgewandelt (Parakeet, Cohere Transcribe 2 Nano, Whisper oder die Spracherkennung von iOS). Die Aufnahme wird gelöscht, sobald ihr Text fertig ist. Das gilt auch für das Diktat direkt in der Tastatur (siehe unten).
- **Importiertes Audio:** Sprachmemos und Sprachnachrichten, die du mit Blitztext teilst, werden auf deinem iPhone umgewandelt und transkribiert; die Kopien werden danach gelöscht.
- **Schreibmodi mit Apple Intelligence:** laufen auf deinem iPhone.
- **Verlauf (optional):** auf deinem iPhone gespeichert, durch den Datenschutz von iOS geschützt und nur zwischen App und Tastatur geteilt, so lange aufbewahrt, wie du wählst (aus, 24 Stunden, 7 Tage oder 30 Tage; Standard 7 Tage). Er ist nicht Teil von iCloud- oder Computer-Backups.
- **Meetings:** werden auf deinem iPhone aufgenommen, transkribiert und nach Personen getrennt. Das Audio wird nach der Auswertung gelöscht; ein Meeting, das nie ausgewertet wurde, behält sein Audio 30 Tage, dann wird es ebenfalls gelöscht. Transkript und Zusammenfassung bleiben auf deinem iPhone, bis du sie löschst, und sind nicht Teil von iCloud- oder Computer-Backups. Mit Apple Intelligence entsteht die Zusammenfassung auf deinem iPhone; sonst nur über deinen eigenen Modell-Anbieter, wenn du es erlaubt hast (siehe unten).
- **Einstellungen, Wörterbuch und eigene Modi:** lokaler Speicher der App.
- **API-Keys** für einen optionalen Modell-Anbieter: im iOS-Schlüsselbund, nur auf diesem Gerät.
- **Zwischenablage:** Jedes Ergebnis wird auch in die Zwischenablage kopiert. iOS bietet sie unter Umständen auf deinen anderen Geräten an (Universelle Zwischenablage).

### Tastatur

Ist „Diktat direkt in der Tastatur“ an (siehe unten), nimmt die Tastatur im Modus Blitztext selbst auf. Sonst, in allen anderen Modi und bis die Tastatur für ihr eigenes Diktat bereit ist, nimmt die Blitztext-App auf; die Tastatur sendet dann nur Start und Stopp und fügt das Ergebnis ein. Für beides braucht sie vollen Zugriff. Was du tippst, zeichnet die Tastatur nicht auf. Den Text um den Cursor liest sie in zwei Fällen:

- um das Ergebnis in das Feld einzufügen, in dem du begonnen hast; diesen Text behält sie nur für das laufende Diktat auf deinem iPhone.
- wenn du „Kontext“ einschaltest: Dann geht der Text um den Cursor mit an den Schreibmodus. Mit Apple Intelligence bleibt er auf deinem iPhone; mit deinem eigenen Modell-Anbieter geht er an diesen Anbieter.

Ohne laufende Diktat-Sitzung öffnet ein Tipp auf „Blitztext öffnen“ in der Tastatur die Blitztext-App, die dann aufnimmt. „Tastatur jetzt starten“ in den Optionen der App macht die Tastatur ohne diesen Schritt bereit.

**Diktat direkt in der Tastatur.** Mit „Direkt in der Tastatur diktieren“ unter Optionen > Tastatur (bei neuen Installationen an, dort abschaltbar) nimmt die Blitztext-Tastatur im Modus Blitztext selbst auf, sobald du auf „Diktat starten“ tippst, höchstens 60 Sekunden lang, und wandelt die Sprache auf deinem iPhone in Text um. Dafür fragt iOS nach dem Mikrofon und zeigt während der Aufnahme den orangen Punkt. Die Tastatur nutzt das Sprachmodell, das die App schon geladen hat (Parakeet oder Cohere Transcribe 2 Nano); die App gibt ihr eine Kopie davon, die Tastatur selbst lädt nichts herunter. Die Aufnahme verlässt dein iPhone nie und wird gelöscht, sobald der Text da ist; wird ein Diktat unterbrochen, löschen Tastatur oder App die Datei beim nächsten Start. Nur solange diese Option an ist, legt Blitztext dein Wörterbuch und deine Ersetzungen in den Speicher, den App und Tastatur teilen, und entfernt sie, wenn du sie ausschaltest. Der Text landet in dem Feld, in dem du diktiert hast, und im Verlauf, wenn der Verlauf an ist; ist er aus, speichert die Tastatur nichts. Laufende Musik pausiert während eines Diktats in der Tastatur. Zur Fehlersuche hält Blitztext Schritte und Zeiten ohne Text fest; sie gehen nur raus, wenn du „Feedback senden“ wählst.

### Wann Daten dein iPhone verlassen

- **Modell-Download:** Sprachmodelle kommen von Hugging Face (huggingface.co). Hugging Face sieht die Anfrage, wie bei jedem Download. Parakeet (etwa 630 MB) lädt beim Einrichten oder wenn du es wählst. Cohere Transcribe 2 Nano (etwa 530 MB) lädt nur, wenn du es unter Optionen > Spracherkennung wählst; es kommt aus einer festen Version eines öffentlichen Core-ML-Exports des Modells von Cohere Labs, und Blitztext prüft jede Datei, bevor es sie nutzt. Blitztext schickt dabei kein Konto und keine Anmeldung mit (beim Nano-Download auch keine Cookies), und weder Audio noch Text noch Wörterbuch gehen mit. Die Tastatur lädt nichts herunter. Die Spracherkennung von iOS lädt ihre Sprachdaten von Apple.
- **Optionaler Modell-Anbieter:** nur wenn du einen eigenen Anbieter einträgst (OpenAI, Anthropic, Google Gemini, Mistral, OpenRouter oder eine eigene Adresse) und es in der App erlaubst; Blitztext fragt, bevor Text dorthin geht. Dann geht der *Text* direkt von deinem iPhone an diesen Anbieter, wann immer Apple Intelligence nicht übernimmt oder du „Immer Modell-Anbieter“ gewählt hast: Diktate in den Schreibmodi, Meeting-Transkripte für die Zusammenfassung, die Begriffe aus deinem Wörterbuch und mit „Kontext“ der Text um den Cursor. Audio nie. Es gelten dein Vertrag und die Datenschutzbedingungen des Anbieters. Die Erlaubnis kannst du jederzeit unter Optionen > KI-Modi zurücknehmen.
- **Update-Prüfung:** Höchstens einmal am Tag fragt die App den App Store von Apple, ob es eine neuere Version gibt, um auf dem Startbildschirm einen Hinweis zu zeigen. Die Anfrage nennt die App und den Store deiner Region, über dich und dein Gerät nichts außer dem, was jede Anfrage mitbringt, etwa deine IP-Adresse.
- **Feedback:** „Feedback senden“ bereitet eine E-Mail an blitztext@blackboat.com vor, mit App-Version, iOS-Version, Gerätemodell und Angaben zum Sprachmodell. Du siehst alles vor dem Senden und kannst es ändern; die App sendet nichts von selbst.
