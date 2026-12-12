# Pokyny pro agenty (vorssaint-utils, větev intel)

Jediný zdroj pravdy pro Huga i Dádu. `CLAUDE.md` tento soubor jen importuje.
Obecná pravidla přispívání (styl, PR, validace) jsou v `CONTRIBUTING.md`.

## Testy: sestav runner jednou, suity spouštěj opakovaně

Testy běží v jediné binárce `build/metrics-tests`, kterou sestavuje `build.sh`.
Kompilace je inkrementální (`build/objects/tests`), ale každé `--test-suite=…` přes
build.sh ji stejně zkontroluje a přelinkuje. Při opakovaném spouštění suit proto:

```sh
./build.sh --build-tests                      # sestaví runner a zapíše záznam o vstupech
./build.sh --reuse-tests --test-suite=metrics # spustí suitu bez kompilace
./build.sh --reuse-tests --test-suite=repository --test-suite=switcher-model
./build.sh --reuse-tests --list-tests         # seznam suit
```

- `--reuse-tests` nikdy nekompiluje. Spustí runner jen tehdy, když záznam
  `build/metrics-tests.stamp` odpovídá aktuálnímu stavu. Jinak skončí chybou
  s důvodem a příkazem k nápravě. Pak spusť `--build-tests` a pokračuj.
- Záznam pokrývá obsah **celého** `Sources/` a `Tests/`, `build.sh`, cílovou
  architekturu, SDK a toolchain (swiftc, clang, `DEVELOPER_DIR`) a hash samotné
  binárky. Změna kteréhokoli z nich reuse zneplatní, i když se soubor do testů
  nekompiluje. Je to záměr: zbytečný inkrementální rebuild je levný, falešný PASS ne.
- Záznam se maže před každou kompilací testů a zapisuje se až po úspěšném linku,
  pokud se vstupy během kompilace nezměnily. Neúspěšný nebo přerušený build tedy
  reuse nepovolí.
- `--reuse-tests` bez `--test-suite` spustí celý runner a shell testy z `Tests/*.sh`,
  stejně jako `--test`.
- **Nespouštěj `./build/metrics-tests` přímo.** Obchází kontrolu aktuálnosti
  a úklid testovacích plistů v `~/Library/Preferences`, který dělá build.sh.
- Release build (`./build.sh`) runner, záznam ani `build/generated-tests` nemaže,
  takže po něm můžeš dál spouštět suity přes `--reuse-tests`.

Původní režimy zůstávají beze změny: `--test` (kompilace + všechno),
`--test-suite=NAME` (kompilace + vybrané suity), `--list-tests`. I ty zapisují
záznam, takže po nich funguje `--reuse-tests`.

## Kdy co spustit

- **Během vývoje:** po změně kódu jednou `--build-tests`, pak cílené suity přes
  `--reuse-tests`. Další změna = další `--build-tests` (inkrementální).
- **Před předáním:** release build `./build.sh` (testovací target nekompiluje
  všechny soubory aplikace, PASS testů neprokazuje, že se aplikace sestaví)
  a relevantní suity nad finálním stavem. Plné `--test` jen tehdy, když to
  rozsah změny opravdu vyžaduje; na Aresu je drahé (viz níže).
- `--install`, `--dev`, podpis a Fan Control se tímto workflow nemění. Žádné
  automatické instalace aplikace.

## Časy na Aresu (Intel i9, MacBookPro16,1)

Měřeno 12. 12. 2026 na `intel` (2e5b73dd) + tato změna, jednotlivé běhy (ne průměry).

| Krok | Čas |
|---|---|
| `--test-suite=metrics` přes build, teplé objekty, nic se nezměnilo | 9,6–11,7 s (z toho suita 0,4 s) |
| totéž hned po release buildu (dřív mazal runner i `generated-tests`) | 33 s |
| `--build-tests`, teplé objekty | 11,4–11,7 s |
| `--reuse-tests` se suitami `switcher-model` + `app-management` | 3,2 s (suity ~1,7 s) |
| režie `--reuse-tests` (otisk vstupů + úklid plistů) | ~1,5 s |
| release `./build.sh`, inkrementálně | 1:08 |
| celý runner bez kompilace a bez shell testů | **10:50** |

Co z toho plyne: na teplém stromu je kompilace levná, plné `--test` je drahé hlavně
runtimem suit. Reuse ušetří ~8–10 s na každé spuštění suit a ~30 s po release buildu,
celou sadu ale nezrychlí. Skutečná úspora je v tom, spouštět jen relevantní suity.
Nejdražší suity v plném běhu: `recorder` 278 s, `recording` 53 s, `notch` 47 s,
`agents` 41 s, `screenshots` 35 s, `settings` 31 s, `feature-hub-layout` 30 s,
`repository` 21 s, `mixer` 20 s; ostatní pod 15 s. Studená kompilace runneru
(prázdné `build/objects/tests`) ani shell testy z `--test` měřené nebyly.

## Omezení

- Inkrementální kompilace spoléhá na mtime souborů (swift driver). Změna obsahu
  bez změny mtime by mohla projít jako „beze změny“; běžná editace, `git checkout`
  ani `git pull` to nedělají.
- Souběžné buildy ve stejném checkoutu (např. Hugo a Dáda naráz) sdílejí `build/`
  a mohou si runner přepsat. Pracujte v oddělených worktree.
- Neznámé přepínače build.sh tiše ignoruje; překlep v `--reuse-tests` spustí release build.

## Známé flaky testy

- `DragSelectionWheelTests.swift:112` (suita `scroll-modifier`) občas selže i na
  čisté `intel` (zjištěno v #2). Neopravuje se zde.
