# Dutch glossary

One Dutch word per term, for `Resources/Languages/nl.*.openorbital-recipe`. Change a term here first, then in every
text, then run `scripts/dev/language-check.py nl`: it reads the tables below. Sources: the drafts in
`docs/STAGE-B-KEYS.md` and the Dutch of macOS 26.

## To confirm

The maintainer has not decided these three yet. Each is used the same way everywhere, so a swap is mechanical.

| English | Now | Alternative | How to swap |
|---|---|---|---|
| Cap | kap | dop | Both are "de" words and only the singular is used: replace the whole word `kap` by `dop` and `Kap` by `Dop` in every `nl.*` file, and in the table below. |
| Any Application | Elke app | Elke toepassing, Alle apps | `action.layouts.anyApplication`, `settings.apps.anyApp.name` and `settings.configure.anyApp` are the name; running text quotes it: replace `'Elke app'` (with the quotes). The other texts without quotes are "Any app" (what works in any app) and may stay. "Alle apps" is close to the header "Lagen over alle apps". |
| Fallback | Terugvaloptie | Fallback, Reserve | One text: `settings.apps.fallback.header`. |

## Style

- Address: "je", never "u". Short and plain, as in macOS.
- Buttons, menu items and switches that do something: imperative ("Voeg toe", "Bewaar"). A title that asks: infinitive
  ("Dit recept toevoegen?"). Headers and names: nouns.
- Sentence case. Keep the ellipsis. Quotes: straight single (`'…'`).
- Stay as they are: product names, keys as printed on the device (Esc, Lock, LOCK, V1), field names of a recipe file
  (`input`, `canHold`), Claude Code's "hooks".
- Other products' words stay as they show them. 3DxWare and SolidCraft have no Dutch, so "Configure › Add
  Application…", "Smart Scrolling", SolidCraft's mode names (Model, Sketch) and its tools (Extrude, Fillet) are English.
- Texts drawn on the device (`device.*`) are shorter than the same thing in the settings: a key is 96 px wide.

## Terms

`Avoid` words are errors in the check, except in a key `Not in` names in full. A missing term is a warning. `Not in` lists keys (with `*`) where the English word
means something else or the Dutch sentence does without it.

| English | Dutch | Avoid | Not in | Why |
|---|---|---|---|---|
| cap | kap | dop, cap | openorbital.solidcraft:command.solidcraft.frame.endcap.label | Short, and what it looks like. To confirm. |
| recipe | recept | | | Draft. |
| key | toets | | device.controller.note.actionUnavailable, settings.addDevice.reason.securityKey, *.settingsKey, *.reservedSettingsKey, error.recipe.language.*, *.read.duplicateKey | Draft, macOS. |
| side key | zijtoets | | | Draft. |
| display key | schermtoets | displaytoets | | The keys around the device's screen. |
| button | knop | | | On a mouse. |
| keystroke | toetsaanslag | | | macOS. |
| shortcut | toetscombinatie | sneltoets, snelkoppeling | backup.leftOut.badFile | macOS. |
| command | opdracht | commando | | Draft. macOS has "commando" in VoiceOver and "opdracht" elsewhere. |
| action | actie | | | Draft. |
| program | programma, hulpprogramma | | | Only for something that connects and may not be an app. |
| app, application | app | applicatie, toepassing | | macOS. |
| app in front | app op de voorgrond | app ervoor, voorste app | | Clearer than the draft "de app ervoor". |
| screen | scherm | | setup.usage.* | |
| live block | live blok | | | A block whose texts its app sends; "live" as in "live tegel". |
| movement, motion | beweging, 'motion' | verplaatsing | openorbital.solidcraft:command.solidcraft.motion.study.label | What the cap gives, and what the view does. The field name `motion` of a recipe stays. |
| block | blok | | | Draft. |
| tile | tegel | | | |
| layer | laag, lagen | | | |
| layout | lay-out | layout, indeling | | macOS. |
| mode | modus, modi | mode | device.*, settings.configure.noScreen.title | |
| own screen, own mode | eigen scherm | eigen modus | device.usage.usageOwnMode | One name for the mode in every text. |
| device | apparaat, apparaten | toestel | import.group.device.detail, device.solidcraft.notConnected.fix, settings.apps.solidcraft.notConnected.fix, setup.solidcraft.notConnected, setup.solidcraft.notRunning | Draft. |
| driver | stuurprogramma | besturingsbestand | | Draft; macOS itself says "besturingsbestand". |
| icon | symbool, symbolen | icoon, iconen, pictogram | | Draft, macOS. |
| icon set | symboolset | | | Draft. |
| backup | back-up | reservekopie | | macOS; the draft said "reservekopie". |
| approve, approval | goedgekeurd, goedkeur, keur | | import.leftOut.never | Draft, macOS. |
| set aside | opzijgezet | | | Draft. |
| pinned | vastgemaakt | vastgepind | | macOS. |
| connected | verbonden | aangesloten | | One word; "sluit aan" only for plugging in. |
| default | standaard | | | macOS. |
| reset | stel opnieuw in, opnieuw instellen, herstel, stel het opnieuw in | | settings.apps.reset.button | macOS: "Stel opnieuw in", "Herstel standaardinstelling". |
| usage | verbruik, gebruik | | setup.usage.waiting, error.recipe.device.usageNeedsPage | Draft. "gebruik" only for a USB usage. |
| plan | abonnement | | device.* | |
| voice | spraak | stem | | Claude's voice input. |
| smooth | vloeiend | soepel | | |
| momentum | uitloop | traagheid | | macOS says "traagheid", which next to "Snelheid" reads as slowness. |
| wheel | wiel | | settings.device.cadMouse.momentumNote | |
| tools (tab) | hulpmiddelen | gereedschap | openorbital.solidcraft:* | |
| setup guide | configuratiegids | | | |
| line weight | lijndikte | | | |
| outline | contour | omtrek | | macOS. |
| prefix | voorvoegsel | | | |
| clipboard | klembord | | | macOS. |
| trash | prullenmand | prullenbak | | macOS. |
| accessibility | toegankelijkheid | | | macOS: the name of the settings page. |
| licence | licentie | | | |
