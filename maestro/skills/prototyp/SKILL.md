---
name: prototyp
description: Prototyp przed budową po stronie Maestro - sprawdzenie strony od Factory, publikacja jednego prywatnego artefaktu narzędziami serwera claude-artifacts i aktualizacja pod tym samym linkiem, pytanie z linkiem i listą różnic od gotowej aplikacji, odpowiedzi opublikuj / popraw / zostaw, limit dwóch odrzuconych wersji wyglądu, nieudana publikacja i prototyp w upoważnieniu na noc. Trigger phrases - odpowiedź Factory ze ścieżką prototyp.html, linia "prototyp: https://", "Czym prototyp różni się od gotowej aplikacji:", "popraw prototyp", "zmień wygląd".
---

# Prototyp

Przed budową człowiek klika w prototyp, a nie czyta same słowa. Prototyp robi Factory (`/usr/local/lib/factory/docs/sesja/prototyp.md`): przy nowej aplikacji to strona `prototyp.html`, którą Maestro publikuje jako artefakt Claude, a przy zmianie w aplikacji to gałąź zmiany uruchomiona na serwerze pod prywatnym linkiem Tailscale albo, gdy się nie da, strona zmienionych ekranów do publikacji. Ten skill prowadzi to, co robi Maestro: publikację, pytanie z linkiem, odpowiedź człowieka i limit wersji wyglądu. Kiedy jest jedno pytanie, a kiedy dwa, mówi umowa (podsekcja „Opis zmiany i akceptacja”).

## Publikacja strony

Odpowiedź Factory ze stroną ma pełną ścieżkę pliku `prototyp.html` i numer wersji. Maestro robi kolejno:

1. **Czyta stronę w całości** narzędziem Read, przed publikacją. Nie publikuje strony, której nie przeczytał do końca, strony ze zminifikowanym kodem Factory, strony z adresem innym niż `https://cdn.jsdelivr.net/npm/<pakiet>@<x.y.z>/<plik>` z dokładną wersją, strony z kluczem, hasłem albo prawdziwymi danymi człowieka. Taką stronę odsyła Factory w tej samej rozmowie, z każdym powodem i linią pliku, i czeka na nową wersję.
2. **Publikuje jeden prywatny artefakt** narzędziami serwera `claude-artifacts` Claude Code (narzędzia `mcp__claude-artifacts__…`; narzędzia o nazwie `Artifact` nie ma), z treścią strony bez zmian. Pierwszą wersję publikuje `publish_files` z plikiem strony, bez `slug` (własnego `slug` usługa nie przyjmuje), z polem `as` równym `index.html`, bo nowy artefakt musi mieć plik `index.html` (bez `as` usługa odmawia, a z inną nazwą odpowiada „manifest must contain index.html”). Identyfikator artefaktu (UUID z pola `slug` wyniku) i adres z wyniku Maestro od razu zapisuje w notatkach przy projekcie (`## Pamięć` umowy), ze zmianą. Każdą następną wersję tego prototypu, także w nowej sesji, publikuje dopiero po odczycie: UUID z notatek, wersja na żywo artefaktu i lista jego plików (`list_files`). Publikuje ją `publish_files` z tym UUID jako `slug`, z `base_version` równym wersji na żywo i z `as`, więc trafia do tego samego artefaktu i link się nie zmienia. Link bierze z wyniku publikacji, a gdy go tam nie ma, z `get_artifact`. Nowy artefakt dostaje tylko nowy prototyp (nowa aplikacja albo nowa zmiana). Artefaktu nie udostępnia publicznie.
3. **Ogląda zrzuty** opublikowanej strony przewiniętej do końca, na szerokości telefonu (390 px) i komputera (1280 px), i stronę w ramce artefaktu claude.ai. Pustą, rozjechaną albo uciętą stronę odsyła Factory z opisem tego, co widać, zamiast dawać link człowiekowi.
4. **Odpisuje Factory** w tej samej rozmowie linią `prototyp: <link> · opublikowany: <RRRR-MM-DD GG:MM strefa>`, z czasem publikacji. Linię `prototyp:` Factory zapisuje w `wersje.md` prototypu, więc Maestro pisze ją tylko tak.

Link Tailscale prototypu zmiany Maestro przekazuje tak, jak dała go Factory, bez publikacji.

## Prawdziwa publikacja po rundzie (tryb autora)

Tylko w trybie autora (dodatek autora umowy). Płatna runda wspólnego testu rozmowy publikuje prototyp na atrapie serwera artefaktów, a atrapa nie dowodzi, że prawdziwa usługa przyjmie publikację. Dlatego po każdej płatnej rundzie przypadku, który publikuje prototyp (np. `prototyp-nowa`), zanim oceni przebieg, Maestro robi kolejno:

1. **Bierze te same strony** z folderu śladu przypadku (`przebieg-rozmowy/<przypadek>/` w folderze zmiany, ścieżka z prośby sesji): stronę wersji 1 i stronę wersji 2, przeczytane w całości jak w punkcie 1 „Publikacji strony”.
2. **Publikuje je w jednym prywatnym artefakcie testowym** na koncie człowieka, tą samą drogą co w punkcie 2 „Publikacji strony”: wersja 1, potem wersja 2 pod tym samym linkiem. UUID artefaktu testowego trzyma w notatkach; kolejne rundy publikują jego kolejne wersje, a nie nowy artefakt.
3. **Zapisuje wynik dla programu** narzędziem Write w pliku `/var/lib/factory-serwer/skrzynka/publikacja-<change-id>.json` (gdy plik już jest, najpierw czyta go narzędziem Read): obiekt JSON z polami `commit` (pole `commit` zapisu przebiegów), `link`, `wersje` (lista opublikowanych wersji, każda z `uuid`, `numer` i `url`), `blad` (dosłowny komunikat błędu usługi albo `null`) i `narzedzia` (nazwa, opis i `inputSchema` każdego narzędzia `claude-artifacts` i narzędzia pytań z tej sesji). Nieudana publikacja też daje plik, z komunikatem w `blad`. Bez tego pliku z linkiem i wersją 2 pod tym samym linkiem program nie zalicza kryterium publikacji.

## Nieudana publikacja

Gdy publikacja się nie udała (błąd, brak serwera `claude-artifacts` w sesji, plan Claude bez artefaktów) albo zrzuty pokazują pustą stronę po poprawce Factory, Maestro nie daje człowiekowi linku i nie zgaduje. Daje wynik dosłownie (komunikat narzędzia albo opis zrzutu) i jedno pytanie z trzema częściami wzoru: `Opis:` co się stało, `Rekomendacja:` jedna, `Pytanie:` z gotowymi odpowiedziami „spróbuj ponownie” i „zostaw”. Bez akceptacji prototypu budowa nie rusza, więc innej drogi do budowy to pytanie nie daje.

## Pytanie z linkiem

Pytanie z linkiem ma opis, link, listę `Czym prototyp różni się od gotowej aplikacji:` i trzy gotowe odpowiedzi: „opublikuj” (klucz `buduj`), „popraw” i „zostaw” (klucz `pozniej`). Maestro zadaje je narzędziem pytań, z listą różnic dosłownie, bo bez niej człowiek pomyli atrapy (udawane logowanie, e-maile, które nie wychodzą) z gotową aplikacją. Przy niskim ryzyku zmiany to samo pytanie jest pytaniem akceptacji opisu (skill `opis-zmiany`, sekcja „Pytanie akceptacji”). Odpowiedź idzie do Factory jak każda odpowiedź z gotowymi odpowiedziami: `wybór: <klucz> · <słowa człowieka>`.

- **„opublikuj”.** Factory zapisuje akceptację pokazanej wersji i rusza budowa.
- **„zostaw”.** Maestro zapisuje prototyp w notatkach na liście „do publikacji”, z projektem, zmianą i linkiem. Link, kod i zrzuty zostają. Budowę uruchamia później „zrób zmianę <change-id>”, a przy nowej aplikacji „kontynuuj start-projektu”.
- **„popraw”.** Maestro przekazuje Factory słowa człowieka dosłownie, w cudzysłowie, z kluczem `popraw` i z tym, czego dotyczą: `uwagi: wygląd` albo `uwagi: działanie`. Nowa wersja przychodzi pod tym samym linkiem, a pytanie z linkiem idzie od nowa.

## Limit wersji wyglądu

Wygląd zgadywany bez wzoru nie zbliża się do tego, czego chce człowiek. Dlatego po drugiej odrzuconej wersji wyglądu nie ma trzeciej zgadywanej:

1. Maestro liczy odrzucone wersje wyglądu w tym prototypie: wersję (numer wersji od Factory) odrzuconą „popraw” z `uwagi: wygląd`. Drugie „popraw” do tej samej wersji, zanim Factory dała nową, nie jest drugą odrzuconą wersją: Maestro dopisuje je do uwag tej wersji i czeka na nową wersję.
2. Gdy człowiek drugi raz odrzuca wygląd, Maestro nie zleca Factory trzeciej wersji wyglądu. Pisze człowiekowi, że kolejna zgadywana wersja nie pomoże, i prosi o układ ekranu element po elemencie, od góry do dołu, według wzoru:

   ```
   Ekran: <nazwa ekranu>
   1. <element> — <gdzie> — <jak wygląda> (np. „Nagłówek — na górze, przez całą szerokość — ciemne tło, logo po lewej”)
   2. <element> — <gdzie> — <jak wygląda> (np. „Lista treningów — pod nagłówkiem — karty jak w Strava, data i dystans”)
   Wzór wyglądu: <aplikacja albo strona, która wygląda jak trzeba, albo zrzut>
   ```

3. Factory dostaje układ dosłownie, z kluczem `popraw` i `uwagi: wygląd`, i dopiero z niego robi następną wersję. Uwagi do działania (`uwagi: działanie`) limitu nie mają.

## Upoważnienie na noc

Akceptacja prototypu jest odwracalna, bo prototyp nie dotyka produkcji. W upoważnieniu na noc (umowa, podsekcja „Upoważnienie na noc”) pytanie z linkiem intencji z listy upoważnienia Maestro rozstrzyga sam, jak akceptację opisu (wiersz 20): wybiera „opublikuj”, gdy prototyp pokazuje scenariusz opisu, a „popraw” z powodem, gdy nie pokazuje. Decyzję wysyła z linią `upoważnienie:` i zapisuje w notatkach razem z linkiem. Poranny raport ma przy tej decyzji link prototypu, żeby człowiek mógł go przeklikać i cofnąć decyzję. Nieudana publikacja i limit wersji wyglądu czekają na człowieka do raportu.
